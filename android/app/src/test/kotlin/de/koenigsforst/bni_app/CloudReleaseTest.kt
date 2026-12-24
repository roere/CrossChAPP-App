package de.koenigsforst.bni_app

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CloudReleaseTest {
    @Test fun adminAddressesResolveToTheSameManifest() {
        val expected = "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json"
        for (address in listOf(
            "https://cloud.roederstein.de/index.php/s/ReadOnlyFixture123",
            "https://cloud.roederstein.de/s/ReadOnlyFixture123/",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/BNI-App-0.1.2-build3.apk",
        )) assertEquals(expected, CloudRelease.feedForAddress(address).toString())
    }

    @Test fun invalidAdminAddressesAreRejected() {
        for (address in listOf(
            "", "http://cloud.roederstein.de/s/ReadOnlyFixture123",
            "https://example.com/app.apk",
            "https://user@cloud.roederstein.de/s/ReadOnlyFixture123",
            "https://cloud.roederstein.de/s/ReadOnlyFixture123?x=1",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/../bad.apk",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bad..apk",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/%2e%2e/bad.apk",
        )) assertThrows(Exception::class.java) { CloudRelease.feedForAddress(address) }
    }

    private fun manifest(): JSONObject = JSONObject()
        .put("schemaVersion", 1).put("packageName", CloudRelease.PACKAGE_NAME)
        .put("versionCode", 2).put("versionName", "0.1.1")
        .put("fileName", "BNI-App-0.1.1-build2.apk")
        .put("sha256", "a".repeat(64)).put("bytes", 44_650_088)

    private fun reject(change: (JSONObject) -> Unit) {
        val json = manifest().also(change)
        assertThrows(Exception::class.java) { CloudRelease.parse(json.toString()) }
    }

    @Test fun validReleaseRoundTripsAndStaysInsideItsShare() {
        val release = CloudRelease.parse(manifest().toString())
        assertEquals(2L, release.versionCode)
        assertEquals(release, CloudRelease.parse(release.toJson()))
        val feed = CloudRelease.validateFeed("https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json")
        assertEquals("https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/BNI-App-0.1.1-build2.apk", release.downloadUri(feed).toString())
    }

    @Test fun rejectsOtherAppsAndUnsupportedSchemas() {
        reject { it.put("packageName", "another.app") }
        reject { it.put("schemaVersion", 2) }
    }

    @Test fun rejectsNonIntegerAndInvalidVersionCodes() {
        for (code in listOf(0, -1, 2.5, "2", 2_100_000_001L)) reject { it.put("versionCode", code) }
    }

    @Test fun rejectsTraversalAndManifestFileMismatches() {
        for (file in listOf("../other.apk", "https://example.com/app.apk", "BNI-App-0.1.1-build3.apk", "BNI-App-0.1.1-build2.apk?x=1")) {
            reject { it.put("fileName", file) }
        }
        reject { it.put("versionName", "../0.1.1") }
    }

    @Test fun rejectsBrokenHashesAndSizes() {
        reject { it.put("sha256", "not-a-hash") }
        reject { it.put("bytes", 0) }
        reject { it.put("bytes", 1.5) }
    }

    @Test fun rejectsMalformedAndOversizedJson() {
        assertThrows(Exception::class.java) { CloudRelease.parse("<html>offline</html>") }
        assertThrows(Exception::class.java) { CloudRelease.parse(" ".repeat(16_385)) }
    }

    @Test fun acceptsOnlyTheExpectedHttpsFeed() {
        for (url in listOf(
            "http://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json",
            "https://example.com/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json",
            "https://user@cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-updateXjson",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/bni-app-update.json?x=1",
            "https://cloud.roederstein.de/public.php/dav/files/ReadOnlyFixture123/../bni-app-update.json",
        )) assertThrows(Exception::class.java) { CloudRelease.validateFeed(url) }
    }

    @Test fun publicationTimeIsOptionalStrictAndSurvivesCaching() {
        assertNull(CloudRelease.parse(manifest().toString()).publishedAt)
        val json = manifest().put("publishedAt", "2026-12-14T20:00:00Z")
        val release = CloudRelease.parse(json.toString())
        assertEquals("2026-12-14T20:00:00Z", CloudRelease.parse(release.toJson()).publishedAt)
        reject { it.put("publishedAt", "2026-02-30T00:00:00Z") }
        reject { it.put("publishedAt", 123) }
    }
}
