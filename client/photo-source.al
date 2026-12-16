// One result source for the photo screen. These fixtures use only local map coordinates.
class PhotoProcessingResult {
    val kind: String;
    val points: String;
    val captured: String;
    val message: String;

    constructor(kind: String, points: String, captured: String, message: String) {
        this.kind = kind; this.points = points; this.captured = captured; this.message = message;
    }
}

fun readPhotoResult(scenario: String, left: Int, bottom: Int, right: Int, top: Int): PhotoProcessingResult {
    if (scenario == "empty") { return PhotoProcessingResult("empty", "", "", ""); }
    if (scenario == "error") { return PhotoProcessingResult("error", "", "", "The sample could not be processed."); }
    val time = unixTimeMs();
    if (!time.ok) { return PhotoProcessingResult("error", "", "", "Device time is unavailable."); }
    val dx = (right - left) / 3;
    val dy = (top - bottom) / 3;
    // Each row contains local X, local Y, azimuth and distance in GM1 units.
    val first = formatInt(left + dx) + "\t" + formatInt(bottom + dy) + "\t0\t0";
    val second = formatInt(right - dx) + "\t" + formatInt(top - dy) + "\t0\t0";
    return PhotoProcessingResult("points", first + "\n" + second, time.value, "");
}
