from pathlib import Path

m = Path('app/android/app/src/main/AndroidManifest.xml')
s = m.read_text()
perms = '''<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
    <application'''
p = 'com.dexterous.flutterlocalnotifications.'
receivers = f'''<receiver android:exported="false" android:name="{p}ScheduledNotificationReceiver"/>
        <receiver android:exported="false" android:name="{p}ScheduledNotificationBootReceiver">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
            </intent-filter>
        </receiver>
    </application>'''
s = s.replace('<application', perms, 1).replace('</application>', receivers)
m.write_text(s)

g = Path('app/android/app/build.gradle.kts')
s = g.read_text()
assert 'compileOptions {' in s, 'compileOptions nahi mila'
s = s.replace('compileOptions {', 'compileOptions {\n        isCoreLibraryDesugaringEnabled = true', 1)
s += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
g.write_text(s)
