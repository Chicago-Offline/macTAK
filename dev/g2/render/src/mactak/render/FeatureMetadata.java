package mactak.render;

import java.io.File;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import com.atakmap.map.layer.feature.AttributeSet;
import com.atakmap.map.layer.feature.Feature;
import com.atakmap.map.layer.feature.FeatureSet;

/**
 * What 5.5's {@code FeatureDataStoreDeepMapItemQuery.featureToMapItem} puts
 * on a feature's map item for its details (G4.2c2): its title, the
 * Metadata tab's HTML and the Details tab's remarks
 * ({@code attributesToMetadata}), its feature set's name, the file it came
 * from ({@code Utils.getSourceFile}) and whether it can be edited.
 */
final class FeatureMetadata {
    /** The fields {@link #add} appends. */
    static final int FIELDS = 6;
    /** {@code DATE_CUTOFF}: a long "date" or "time" attribute above it is a date. */
    private static final long DATE_CUTOFF = 100000000000L;
    /** {@code MvtSpatialDb.MVT_CONTENT_TYPE}: such a feature set isn't editable. */
    private static final String MVT_CONTENT_TYPE = "MVT";

    private FeatureMetadata() { }

    /**
     * Appends {@link #FIELDS} fields: the title (the feature's name, else
     * the name attribute, else "[Unnamed]"), the HTML and the remarks ("" for
     * both when the feature has no attributes), the feature set's name, the
     * source file's path ("" for none) and "1" when the feature can be edited
     * (its feature set known and not MVT's), else "0".
     */
    static void add(List<String> out, Feature feature, FeatureSet featureSet, File file) {
        final String name = feature.getName();
        final AttributeSet attribs = feature.getAttributes();
        String html = "", remarks = "", title = null;
        if (attribs != null) {
            final StringBuilder h = new StringBuilder(), r = new StringBuilder();
            title = attributesToMetadata(attribs, name, h, r);
            html = h.toString();
            remarks = r.toString();
        }
        out.add(name != null && !name.isEmpty() ? name : title != null ? title : "[Unnamed]");
        out.add(html);
        out.add(remarks);
        out.add(featureSet == null || featureSet.getName() == null ? "" : featureSet.getName());
        out.add(file == null ? "" : file.getAbsolutePath());
        out.add(featureSet != null && !MVT_CONTENT_TYPE.equals(featureSet.getType()) ? "1" : "0");
    }

    /**
     * {@code attributesToMetadata}: the "html" attribute (its newlines made
     * {@code <BR>} when it holds no tags), else a table of every attribute;
     * the remarks likewise. Returns the title it sets: {@code title}, else
     * the name attribute's value, else null.
     */
    static String attributesToMetadata(AttributeSet attribs, String title, StringBuilder html,
                                       StringBuilder remarks) {
        final String nameKey = findNameAttribute(attribs);
        String htmlAttribute = null;
        if (attribs.containsAttribute("html")) htmlAttribute = attribs.getStringAttribute("html");
        if (htmlAttribute != null && !htmlAttribute.isEmpty()) {
            String str = htmlAttribute;
            // XXX (5.5) - replace newlines with HTML line breaks if the content does not contain tags
            if (str.indexOf('<') < 0 && str.indexOf('>') < 0) str = str.replace("\n", "<BR>");
            html.append(str);
            remarks.append(html);
        } else {
            html.append("<html><body><table border=\"1\"><tr><th>Field Name</th><th>Field Value</th></tr>");
            for (String s : attribs.getAttributeNames()) {
                // only a "name*" attribute if there is no title, or it is the primary name attribute
                if (s.startsWith("name") && ((title != null) || (nameKey != null && !nameKey.equals(s)))) continue;
                remarks.append(s).append(": ").append(attributeAsString(attribs, s, true)).append("\n");
                html.append("<tr><td>").append(s).append("</td><td>")
                        .append(attributeAsString(attribs, s, false)).append("</td></tr>");
            }
            html.append("</table></body></html>");
        }
        if (title != null) return title;
        if (nameKey != null) {
            final String v = attribs.getStringAttribute(nameKey);
            if (v != null && !v.isEmpty()) return v;
        }
        return null;
    }

    /** {@code findNameAttribute}: the first of 5.5's name keys the attributes hold. */
    static String findNameAttribute(AttributeSet attrs) {
        final Locale locale = Locale.getDefault();
        final String lang = locale.getDisplayLanguage().toLowerCase(locale);
        final String script = locale.getDisplayScript().toLowerCase(locale);
        final String[] keys = {"name", "name:" + lang, "name_" + lang, "name:" + script, "NAME", "Name"};
        for (String key : keys)
            if (attrs.containsAttribute(key)) return key;
        return null;
    }

    /** {@code getAttributeAsString}: a long "date"/"time" past the cutoff as a date, unless raw. */
    private static String attributeAsString(AttributeSet attribs, String name, boolean raw) {
        final Class<?> type = attribs.getAttributeType(name);
        if (type == null) return "";
        if (type.equals(String.class)) return attribs.getStringAttribute(name);
        if (type.equals(Integer.TYPE) || type.equals(Integer.class))
            return String.valueOf(attribs.getIntAttribute(name));
        if (type.equals(Double.TYPE) || type.equals(Double.class))
            return String.valueOf(attribs.getDoubleAttribute(name));
        if (type.equals(Long.TYPE) || type.equals(Long.class)) {
            final long val = attribs.getLongAttribute(name);
            if (raw) return String.valueOf(val);
            final String lower = name.toLowerCase(Locale.getDefault());
            if ((lower.contains("date") || lower.contains("time")) && val > DATE_CUTOFF)
                return new SimpleDateFormat("MM/dd/yyyy, HH:mm", Locale.getDefault()).format(new Date(val));
            return String.valueOf(val);
        }
        return "";
    }
}
