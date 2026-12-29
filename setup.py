import wave, math, struct, re, os

os.makedirs("assets", exist_ok=True)
with wave.open("assets/alert.mp3", "w") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(22050)
    frames = bytearray()
    for i in range(22050 * 2):
        freq = 880 if (i // 3500) % 2 == 0 else 1174
        val = int(28000 * math.sin(2 * math.pi * freq * i / 22050))
        frames.extend(struct.pack("<h", val))
    w.writeframes(frames)

with open("android/app/build.gradle.kts", "r") as f:
    gt = f.read()

signing_imports = """import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
"""
gt = signing_imports + "\n" + gt
gt = gt.replace("flutter.compileSdkVersion", "36")
gt = gt.replace("flutter.minSdkVersion", "23")
gt = gt.replace("flutter.targetSdkVersion", "36")
gt = re.sub(r"compileOptions\s*\{", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", gt)
gt = re.sub(r"android\s*\{", """android {
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }""", gt)
gt = re.sub(r"buildTypes\s*\{", """buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = false
            isShrinkResources = false
        }""", gt)
gt = gt.replace("signingConfig = signingConfigs.getByName(\"debug\")", "signingConfig = signingConfigs.getByName(\"release\")")

if "desugar_jdk_libs" not in gt:
    gt += "\ndependencies {\n    coreLibraryDesugaring(\"com.android.tools:desugar_jdk_libs:2.1.4\")\n}\n"
with open("android/app/build.gradle.kts", "w") as f:
    f.write(gt)

with open("android/app/src/main/AndroidManifest.xml", "r", encoding="utf-8") as f:
    mt = f.read()
mt = mt.replace("android:label=\"asmaa_driver\"", "android:label=\"كابتن أسماء المصطفى\"")
perms = """
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
    <uses-permission android:name="android.permission.ACCESS_BACKGROUND_LOCATION"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.CAMERA"/>
    <uses-permission android:name="android.permission.RECORD_AUDIO"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.CALL_PHONE"/>
    <uses-permission android:name="android.permission.VIBRATE"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
    <queries>
        <package android:name="com.whatsapp"/>
        <package android:name="com.whatsapp.w4b"/>
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="whatsapp"/></intent>
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="geo"/></intent>
        <intent><action android:name="android.intent.action.DIAL"/><data android:scheme="tel"/></intent>
    </queries>
"""
os.makedirs("android/app/src/main/res/xml", exist_ok=True)
with open("android/app/src/main/res/xml/network_security_config.xml", "w", encoding="utf-8") as nf:
    nf.write('<?xml version="1.0" encoding="utf-8"?><network-security-config><base-config cleartextTrafficPermitted="true"><trust-anchors><certificates src="system"/></trust-anchors></base-config></network-security-config>')

mt = mt.replace("<application", perms + '\n    <application android:networkSecurityConfig="@xml/network_security_config"')
mt = mt.replace("</application>", '    <service android:name="com.baseflow.geolocator.GeolocatorLocationService" android:exported="false" android:foregroundServiceType="location" />\n    </application>')
with open("android/app/src/main/AndroidManifest.xml", "w", encoding="utf-8") as f:
    f.write(mt)
