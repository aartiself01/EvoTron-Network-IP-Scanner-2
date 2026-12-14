import pathlib
import re
import sys

NAME = "EvoTron Network IP Scanner"
COMPANY = "EvoTron"


def edit(path, fn):
    p = pathlib.Path(path)
    if not p.exists():
        print("skip (missing):", path)
        return
    s = p.read_text(encoding="utf-8")
    p.write_text(fn(s), encoding="utf-8")
    print("patched:", path)


def android():
    perms = (
        '    <uses-permission android:name="android.permission.INTERNET"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n'
        '    <uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>\n'
    )

    def f(s):
        if "android.permission.INTERNET" not in s:
            s = s.replace("<application", perms + "    <application", 1)
        return re.sub(r'android:label="[^"]*"', 'android:label="%s"' % NAME, s, count=1)

    edit("android/app/src/main/AndroidManifest.xml", f)

    # Android 10+ hides the ARP table (MAC addresses) from apps targeting API 29+.
    # This app is side-loaded, so we target API 28 to keep MAC addresses readable.
    def gradle(path):
        def g(s):
            s = re.sub(r"targetSdk\s*=\s*flutter\.targetSdkVersion", "targetSdk = 28", s)
            s = re.sub(r"targetSdkVersion\s+flutter\.targetSdkVersion", "targetSdkVersion 28", s)
            if "checkReleaseBuilds" not in s:
                if path.endswith(".kts"):
                    lint = "    lint {\n        checkReleaseBuilds = false\n        abortOnError = false\n    }\n"
                else:
                    lint = "    lint {\n        checkReleaseBuilds false\n        abortOnError false\n    }\n"
                s = re.sub(r"(^android\s*\{[ \t]*\n)", lambda mm: mm.group(1) + lint, s, count=1, flags=re.M)
            return s
        edit(path, g)

    gradle("android/app/build.gradle.kts")
    gradle("android/app/build.gradle")


def windows():
    edit("windows/runner/main.cpp",
         lambda s: re.sub(r'window\.Create\(L"[^"]*"', 'window.Create(L"%s"' % NAME, s, count=1))

    def rc(s):
        s = re.sub(r'(VALUE "(?:FileDescription|ProductName)",\s*")[^"]*(")', r'\g<1>%s\g<2>' % NAME, s)
        s = re.sub(r'(VALUE "CompanyName",\s*")[^"]*(")', r'\g<1>%s\g<2>' % COMPANY, s)
        return s

    edit("windows/runner/Runner.rc", rc)


if __name__ == "__main__":
    {"android": android, "windows": windows}[sys.argv[1]]()
