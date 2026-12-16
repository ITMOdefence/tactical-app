// Populate the same database using the original group ABI. No GM2 writes on the wire.
fun main() {
    val group = dbCreateGroup("1\towner\tOwner\tLegacy\t1000\t1\t1\t7\t0\t0\t0\t0\t-1000000\t-1000000\t1000000\t1000000\t1000000\t0");
    if (!group.ok) { println("FAIL create"); return; }
    var i = 0;
    while (i < 67) {
        val prefix = formatInt(2 + i) + "\t1\t1\t7\t1\t1100\t\t";
        if (i == 32 || i == 66) {
            if (!dbSaveGroupDetectionGeo(prefix + "59938630\t30314130\t9000\t3000\t\t00ff").ok) {
                println("FAIL geo"); return;
            }
        } else {
            if (!dbSaveGroupDetection(prefix + "10\t-20\t9000\t3000\t\t00ff").ok) {
                println("FAIL v1"); return;
            }
        }
        i = i + 1;
    }
    if (!dbGetGroupDetection("1").ok || !dbGetMapPoint("1").ok ||
        dbGetGroupDetection("33").errorCode != 12 || dbGetMapPoint("33").errorCode != 12 ||
        dbListGroupPoints("1", "32").errorCode != 12 ||
        dbReadMapSnapshot("1", "1:68:68:32").errorCode != 12) { println("FAIL legacy ABI"); return; }
    println("MIXED PASS");
}
