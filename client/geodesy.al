// CORDIC angles in 10^-7 degrees and vector components in units of 10^-9.
class GeoVector {
    val x: Int;
    val y: Int;
    val angle: Int;
    constructor(x: Int, y: Int, angle: Int) {
        this.x = x; this.y = y; this.angle = angle;
    }
}

fun rotateGeo(xStart: Int, yStart: Int, angleStart: Int, measure: Bool): GeoVector {
    val steps = "450000000 265650512 140362435 71250163 35763344 17899106 8951737 4476142 2238105 1119057 559529 279765 139882 69941 34971 17485 8743 4371 2186 1093 546 273 137 68 34 17 9 4 2 1";
    var x = xStart; var y = yStart; var angle = angleStart;
    var scale = 1; var i = 0;
    while (i < 30) {
        val step = parseInt(getField(steps, " ", i).value).value;
        var direction = 1;
        if ((measure && y >= 0) || (!measure && angle < 0)) { direction = -1; }
        val nextX = x - direction * (y / scale);
        y = y + direction * (x / scale);
        x = nextX;
        angle = angle - direction * step;
        scale = scale * 2;
        i = i + 1;
    }
    return GeoVector(x, y, angle);
}

fun geoSinCos(angle: Int): GeoVector {
    if (angle == 0) { return GeoVector(1000000000, 0, 0); }
    if (angle == 900000000) { return GeoVector(0, 1000000000, 0); }
    if (angle == -900000000) { return GeoVector(0, -1000000000, 0); }
    if (angle == -1800000000) { return GeoVector(-1000000000, 0, 0); }
    if (angle > 900000000) { return rotateGeo(-607252935, 0, angle - 1800000000, false); }
    if (angle < -900000000) { return rotateGeo(-607252935, 0, angle + 1800000000, false); }
    return rotateGeo(607252935, 0, angle, false);
}

fun geoProduct(left: Int, right: Int): Int {
    // Multiply and divide by 10^9 without a 64-bit intermediate.
    val leftHigh = left / 1000000; val leftMiddle = left / 1000 % 1000; val leftLow = left % 1000;
    val rightHigh = right / 1000000; val rightMiddle = right / 1000 % 1000; val rightLow = right % 1000;
    val low = leftMiddle * rightLow + leftLow * rightMiddle + leftLow * rightLow / 1000;
    val middle = leftHigh * rightLow + leftMiddle * rightMiddle + leftLow * rightHigh + low / 1000;
    return (leftHigh * rightHigh) * 1000 + leftHigh * rightMiddle + leftMiddle * rightHigh + middle / 1000;
}

fun geoE6(angle: Int): Int {
    if (angle < 0) { return (angle - 5) / 10; }
    return (angle + 5) / 10;
}

fun sightingPosition(latitude: Int, longitude: Int, heading: Int, distanceMm: Int): GeoPosition {
    val result = GeoPosition();
    if (latitude < -90000000 || latitude > 90000000 || longitude < -180000000 || longitude > 180000000 ||
        heading < 0 || heading >= 36000 || distanceMm < 0 || distanceMm > 1000000) { return result; }
    // At ranges up to 1 km, sin(delta) and tan(delta) round to the same fixed-point
    // value. Use the local north/east basis on a sphere with radius 6371 km.
    val delta = (distanceMm / 1000 * 15696 + distanceMm % 1000 * 15696 / 1000 + 50) / 100;
    if (delta == 0) { setPair(result, latitude, longitude); return result; }
    var bearing = heading;
    if (bearing >= 18000) { bearing = bearing - 36000; }
    val direction = geoSinCos(bearing * 100000);
    val origin = geoSinCos(latitude * 10);
    val north = geoProduct(delta, direction.x);
    val east = geoProduct(delta, direction.y);
    val radial = origin.x - geoProduct(origin.y, north);
    val height = origin.y + geoProduct(origin.x, north);

    var horizontal = 0;
    var change = 0;
    if (east == 0) {
        horizontal = radial;
        if (radial < 0) { horizontal = -radial; change = 180000000; }
    } else {
        if (radial >= 0) {
            val rotated = rotateGeo(radial, east, 0, true);
            horizontal = geoProduct(rotated.x, 607252935);
            change = geoE6(rotated.angle);
        } else {
            val rotated = rotateGeo(-radial, -east, 0, true);
            horizontal = geoProduct(rotated.x, 607252935);
            if (east > 0) { change = 180000000 + geoE6(rotated.angle); }
            else { change = -180000000 + geoE6(rotated.angle); }
        }
    }
    var destinationLatitude = geoE6(rotateGeo(horizontal, height, 0, true).angle);
    if (destinationLatitude > 90000000) { destinationLatitude = 90000000; }
    if (destinationLatitude < -90000000) { destinationLatitude = -90000000; }
    var destinationLongitude = longitude + change;
    if (destinationLongitude >= 180000000) { destinationLongitude = destinationLongitude - 360000000; }
    if (destinationLongitude < -180000000) { destinationLongitude = destinationLongitude + 360000000; }
    setPair(result, destinationLatitude, destinationLongitude);
    return result;
}
