// CVless main, POST /v1/detect: JPEG in, persons with optional positions out.
class SightingOffset {
    val distanceMm: Int;
    val azimuthCdeg: Int;
    constructor(distanceMm: Int, azimuthCdeg: Int) {
        this.distanceMm = distanceMm;
        this.azimuthCdeg = azimuthCdeg;
    }
}

fun joinFields(text: String, separator: String): String {
    var joined = "";
    var i = 0;
    var part = getField(text, separator, i);
    while (part.ok) {
        joined = joined + part.value;
        i = i + 1;
        part = getField(text, separator, i);
    }
    return joined;
}

// FastAPI emits JSON floats, including scientific notation. Keep eight
// significant digits before rounding to millimetres or centidegrees.
fun cvlessFixed(text: String, places: Int): IntResult {
    if (text == "" || utf8Size(text).value > 30) { return parseInt(""); }
    var exponent = 0;
    val scientific = getField(text, "e", 1);
    if (scientific.ok) {
        val parsed = parseInt(scientific.value);
        if (!parsed.ok || parsed.value < -324 || parsed.value > 308 ||
            getField(text, "e", 2).ok) { return parseInt(""); }
        exponent = parsed.value;
    }
    var mantissa = getField(text, "e", 0).value;
    if (mantissa == "") { return parseInt(""); }
    var sign = 1;
    if (getField(mantissa, "-", 0).value == "") {
        sign = -1;
        mantissa = getField(mantissa, "-", 1).value;
        if (getField(getField(text, "e", 0).value, "-", 2).ok) { return parseInt(""); }
    }
    val whole = getField(mantissa, ".", 0).value;
    val fraction = getField(mantissa, ".", 1);
    if (whole == "" || getField(mantissa, ".", 2).ok || (fraction.ok && fraction.value == "")) {
        return parseInt("");
    }
    var digits = whole;
    var shift = exponent + places;
    if (fraction.ok) {
        digits = digits + fraction.value;
        shift = shift - utf8Size(fraction.value).value;
    }
    var value = 0;
    var significant = 0;
    while (digits != "") {
        var digit = 0;
        while (digit < 10 && getField(digits, formatInt(digit), 0).value != "") {
            digit = digit + 1;
        }
        if (digit == 10) { return parseInt(""); }
        val separator = formatInt(digit);
        digits = slice(digits, separator, 1, count(digits, separator));
        if (significant < 8) {
            value = value * 10 + digit;
            if (value != 0) { significant = significant + 1; }
        } else { shift = shift + 1; }
    }
    if (value == 0 || shift < -8) { return parseInt("0"); }
    while (shift > 0) {
        if (value > 214748364) { return parseInt(""); }
        value = value * 10;
        shift = shift - 1;
    }
    while (shift < -1) { value = value / 10; shift = shift + 1; }
    if (shift == -1) { value = (value + 5) / 10; }
    return parseInt(formatInt(sign * value));
}

fun cvlessValue(position: String, key: String, places: Int): IntResult {
    val token = getField(position, "\"" + key + "\":", 1);
    if (!token.ok) { return parseInt(""); }
    if (key == "range_m" && getField(token.value, "-", 0).value == "") { return parseInt(""); }
    return cvlessFixed(getField(token.value, ",", 0).value, places);
}

fun centeredSighting(response: String): SightingOffset {
    if (utf8Size(response).value > 32768) { return SightingOffset(-1, 0); }
    val json = joinFields(joinFields(joinFields(joinFields(response, " "), "\n"), "\r"), "\t");
    val persons = getField(json, "\"persons\":[", 1);
    if (!persons.ok) { return SightingOffset(-1, 0); }
    var closest = SightingOffset(-1, 0);
    var smallestAngle = 18001;
    var i = 1;
    var entry = getField(persons.value, "\"position\"", i);
    while (entry.ok) {
        val objectBody = getField(entry.value, "{", 1);
        if (objectBody.ok && getField(entry.value, "{", 0).value == ":" && getField(objectBody.value, "}", 1).ok) {
            val position = getField(objectBody.value, "}", 0).value;
            val distance = cvlessValue(position, "range_m", 3);
            val angle = cvlessValue(position, "azimuth_deg", 2);
            if (distance.ok && distance.value >= 0 && distance.value <= 1000000 && angle.ok &&
                angle.value >= -18000 && angle.value <= 18000) {
                var magnitude = angle.value;
                if (magnitude < 0) { magnitude = -magnitude; }
                if (magnitude < smallestAngle) {
                    smallestAngle = magnitude;
                    closest = SightingOffset(distance.value, angle.value);
                }
            }
        }
        i = i + 1;
        entry = getField(persons.value, "\"position\"", i);
    }
    return closest;
}
