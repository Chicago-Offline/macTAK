// ZipFileWriter.swift — the zip that java.util.zip.ZipOutputStream writes,
// for the data packages the app makes (G4.5b's PlainZipExtractor, and
// G4.5c's MissionPackageBuilder). Entries are deflated (Compression's
// COMPRESSION_ZLIB is raw DEFLATE, zip's method 8), named in UTF-8, with
// the archive comment after the central directory. No zip64: an archive
// past 4 GB, or with more than 65,535 entries, is refused, as ZipArchive
// refuses to read one.
//
// It writes into memory (archive()) or streams into a file (finish()): a
// file's entry is read and deflated a chunk at a time, as ZipOutputStream
// copies a package's files, then its local header gets its CRC and sizes.

import Compression
import Foundation

final class ZipFileWriter {
    private enum Sink {
        case memory
        case file(FileHandle)
    }

    private let sink: Sink
    private var memory = Data()
    /// Bytes written so far: the next entry's offset.
    private var written: UInt64 = 0
    private var central = Data()
    private var count = 0
    /// ZipOutputStream.setComment.
    var comment = ""

    /// A zip built in memory.
    init() { sink = .memory }

    /// A zip streamed into `url`, which is replaced.
    init(writingTo url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw ZipError("can't create \(url.path)")
        }
        sink = .file(try FileHandle(forWritingTo: url))
    }

    /// putNextEntry, write and closeEntry: one deflated entry.
    func add(_ name: String, _ data: Data) throws {
        var chunks: [Data] = [data]
        try add(name) { chunks.isEmpty ? nil : chunks.removeFirst() }
    }

    /// One deflated entry of a file's bytes, read a chunk at a time.
    func add(_ name: String, contentsOf file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try add(name) {
            let chunk = try handle.read(upToCount: Self.chunkSize) ?? Data()
            return chunk.isEmpty ? nil : chunk
        }
    }

    /// The finished archive, from memory.
    func archive() -> Data {
        guard case .memory = sink else { preconditionFailure("archive() is for a zip in memory") }
        return memory + end()
    }

    /// Writes the central directory and closes the file.
    func finish() throws {
        guard case .file(let handle) = sink else { preconditionFailure("finish() is for a zip in a file") }
        try handle.write(contentsOf: end())
        try handle.close()
    }

    /// Closes the file unfinished (a build that failed).
    func abandon() {
        if case .file(let handle) = sink { try? handle.close() }
    }

    private static let chunkSize = 1 << 20

    /// The entry whose bytes `next` hands out, until nil.
    private func add(_ name: String, next: () throws -> Data?) throws {
        guard count < 0xFFFF else { throw ZipError("too many entries for a zip without zip64") }
        let nameBytes = Data(name.utf8)
        let offset = written
        let flags: UInt16 = 0x0800              // names are UTF-8
        try write(localHeader(flags: flags, crc: 0, compressed: 0, size: 0, name: nameBytes))
        var crc = UInt32.max
        var size: UInt64 = 0
        var compressed: UInt64 = 0
        let deflater = try Deflater()
        while let chunk = try next() {
            crc = ZipArchive.crc32(chunk, seed: crc)
            size += UInt64(chunk.count)
            let out = try deflater.deflate(chunk, final: false)
            compressed += UInt64(out.count)
            try write(out)
        }
        let tail = try deflater.deflate(Data(), final: true)
        compressed += UInt64(tail.count)
        try write(tail)
        crc = ~crc
        guard size < 0xFFFF_FFFF, compressed < 0xFFFF_FFFF, written < 0xFFFF_FFFF else {
            throw ZipError("too big for a zip without zip64")
        }
        try patch(at: offset, localHeader(flags: flags, crc: crc, compressed: UInt32(compressed),
                                          size: UInt32(size), name: nameBytes))
        central.u32(0x0201_4b50); central.u16(20); central.u16(20); central.u16(flags); central.u16(8)
        central.u16(0); central.u16(0x21); central.u32(crc); central.u32(UInt32(compressed)); central.u32(UInt32(size))
        central.u16(UInt16(nameBytes.count)); central.u16(0); central.u16(0); central.u16(0); central.u16(0)
        central.u32(0); central.u32(UInt32(offset)); central += nameBytes
        count += 1
    }

    private func localHeader(flags: UInt16, crc: UInt32, compressed: UInt32, size: UInt32, name: Data) -> Data {
        var h = Data()
        h.u32(0x0403_4b50); h.u16(20); h.u16(flags); h.u16(8); h.u16(0); h.u16(0x21)
        h.u32(crc); h.u32(compressed); h.u32(size); h.u16(UInt16(name.count)); h.u16(0)
        return h + name
    }

    private func write(_ data: Data) throws {
        switch sink {
        case .memory: memory += data
        case .file(let handle): try handle.write(contentsOf: data)
        }
        written += UInt64(data.count)
    }

    private func patch(at offset: UInt64, _ data: Data) throws {
        switch sink {
        case .memory:
            memory.replaceSubrange(Int(offset)..<Int(offset) + data.count, with: data)
        case .file(let handle):
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: data)
            try handle.seekToEnd()
        }
    }

    private func end() -> Data {
        var data = central
        let commentBytes = Data(comment.utf8.prefix(0xFFFF))
        data.u32(0x0605_4b50); data.u16(0); data.u16(0); data.u16(UInt16(count)); data.u16(UInt16(count))
        data.u32(UInt32(central.count)); data.u32(UInt32(written)); data.u16(UInt16(commentBytes.count))
        data += commentBytes
        return data
    }
}

/// Raw DEFLATE a chunk at a time (compression_stream).
private final class Deflater {
    private let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    private var buffer = [UInt8](repeating: 0, count: 1 << 16)
    /// Where an empty input points: compression_stream wants a pointer.
    private static let noBytes = UnsafePointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1))

    init() throws {
        guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            stream.deallocate()
            throw ZipError("deflate failed")
        }
    }

    deinit {
        compression_stream_destroy(stream)
        stream.deallocate()
    }

    /// The deflated bytes `input` gives now; with `final`, the rest.
    func deflate(_ input: Data, final: Bool) throws -> Data {
        var out = Data()
        let flags = final ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
        try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            stream.pointee.src_ptr = src.bindMemory(to: UInt8.self).baseAddress.map(UnsafePointer.init) ?? Self.noBytes
            stream.pointee.src_size = src.count
            while true {
                let status: compression_status = buffer.withUnsafeMutableBufferPointer { dst in
                    stream.pointee.dst_ptr = dst.baseAddress!
                    stream.pointee.dst_size = dst.count
                    let s = compression_stream_process(stream, flags)
                    out.append(dst.baseAddress!, count: dst.count - stream.pointee.dst_size)
                    return s
                }
                switch status {
                case COMPRESSION_STATUS_END:
                    return
                case COMPRESSION_STATUS_OK:
                    // all taken and room left over: nothing more to give yet
                    if !final && stream.pointee.src_size == 0 && stream.pointee.dst_size > 0 { return }
                default:
                    throw ZipError("deflate failed")
                }
            }
        }
        return out
    }
}

private extension Data {
    mutating func u16(_ v: UInt16) { append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8)]) }
    mutating func u32(_ v: UInt32) { u16(UInt16(v & 0xFFFF)); u16(UInt16(v >> 16)) }
}
