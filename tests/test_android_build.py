"""How app/android/app/build.gradle.kts packs the Android builds."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def test_only_the_github_apk_packs_its_libraries_compressed():
    # Every update of the APK from GitHub is a full download, so its size
    # counts there. Google Play makes its own downloads from the bundle, and
    # that build keeps the default: libraries used in place, not unpacked.
    gradle = (ROOT / "app/android/app/build.gradle.kts").read_text()
    code = " ".join(re.sub(r"//.*", "", gradle).split())
    # Flutter names arm64 alone for that APK, and three processor types for
    # a bundle.
    assert ('val arm64OnlyApk = project.findProperty("target-platform")'
            '?.toString() == "android-arm64" && ') in code
    assert ("if (arm64OnlyApk) { packaging { jniLibs { "
            "useLegacyPackaging = true } } }") in code
    assert code.count("useLegacyPackaging") == 1
