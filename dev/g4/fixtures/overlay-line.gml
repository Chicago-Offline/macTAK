<?xml version="1.0" encoding="utf-8" ?>
<!-- G4.2a's GML fixture (dev/g4/test/ogr-families.sh): overlay-line.kml's
     line, red through OGR's OGR_STYLE field. No .xsd: the GML driver reads
     the schema from the file and writes no .gfs. -->
<ogr:FeatureCollection
     xmlns:ogr="http://ogr.maptools.org/"
     xmlns:gml="http://www.opengis.net/gml">
  <gml:featureMember>
    <ogr:line fid="line.0">
      <ogr:geometryProperty><gml:LineString srsName="EPSG:4326"><gml:coordinates>-122.4462,37.795 -122.4438,37.795</gml:coordinates></gml:LineString></ogr:geometryProperty>
      <ogr:name>G4.2a line</ogr:name>
      <ogr:OGR_STYLE>PEN(c:#FF0000,w:8px)</ogr:OGR_STYLE>
    </ogr:line>
  </gml:featureMember>
</ogr:FeatureCollection>
