// One result source for the photo screen. These fixtures use WGS 84 coordinates.
class PhotoProcessingResult {
    val kind: String;
    val points: String;
    val captured: String;
    val message: String;

    constructor(kind: String, points: String, captured: String, message: String) {
        this.kind = kind; this.points = points; this.captured = captured; this.message = message;
    }
}

fun readPhotoResult(scenario: String): PhotoProcessingResult {
    if (scenario == "empty") { return PhotoProcessingResult("empty", "", "", ""); }
    if (scenario == "error") { return PhotoProcessingResult("error", "", "", "The sample could not be processed."); }
    val time = unixTimeMs();
    if (!time.ok) { return PhotoProcessingResult("error", "", "", "Device time is unavailable."); }
    val first = "59938880\t30313830\t0\t0";
    val second = "59938380\t30314430\t0\t0";
    return PhotoProcessingResult("points", first + "\n" + second, time.value, "");
}
