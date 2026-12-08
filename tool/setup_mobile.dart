import 'dart:io';

const _scheme = 'com.hucham.taskflow';
const _host = 'auth-callback';

Future<void> main(List<String> arguments) async {
  final root = Directory.current;
  if (!File('${root.path}/lib/main.dart').existsSync() ||
      !File('${root.path}/pubspec.yaml').readAsStringSync().startsWith('name: taskflow')) {
    stderr.writeln('Run this command from the TaskFlow project folder.');
    exitCode = 1;
    return;
  }

  final requested = arguments.contains('--android-only') ? ['android'] : ['android', 'ios'];
  final missing = requested.where((platform) => !Directory('${root.path}/$platform').existsSync()).toList();
  if (missing.isEmpty) {
    stdout.writeln('The requested platform folders already exist.');
    return;
  }

  final temporary = await Directory.systemTemp.createTemp('taskflow-platforms-');
  final template = Directory('${temporary.path}/taskflow');
  try {
    final flutter = Platform.isWindows ? 'flutter.bat' : 'flutter';
    final process = await Process.start(flutter, [
      'create', '--no-pub', '--empty', '--org', 'com.hucham',
      '--project-name', 'taskflow', '--platforms=${missing.join(',')}', template.path,
    ], runInShell: Platform.isWindows, mode: ProcessStartMode.inheritStdio);
    if (await process.exitCode != 0) throw const FormatException('Flutter could not generate the platform folders.');

    if (missing.contains('android')) await _configureAndroid(template);
    if (missing.contains('ios')) await _configureIos(template);
    for (final platform in missing) {
      await _copyDirectory(Directory('${template.path}/$platform'), Directory('${root.path}/$platform'));
    }
    final metadata = File('${root.path}/.metadata');
    if (!metadata.existsSync()) await File('${template.path}/.metadata').copy(metadata.path);
    stdout.writeln('TaskFlow platform folders created.');
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  } finally {
    final target = await temporary.resolveSymbolicLinks();
    final parent = await Directory.systemTemp.resolveSymbolicLinks();
    if (FileSystemEntity.parentOf(target) == parent) await temporary.delete(recursive: true);
  }
}

Future<void> _copyDirectory(Directory source, Directory destination) async {
  await destination.create();
  await for (final entry in source.list(followLinks: false)) {
    final name = entry.uri.pathSegments.where((segment) => segment.isNotEmpty).last;
    final path = '${destination.path}/$name';
    if (entry is Directory) await _copyDirectory(entry, Directory(path));
    if (entry is File) await entry.copy(path);
  }
}

Future<void> _configureAndroid(Directory app) async {
  final file = File('${app.path}/android/app/src/main/AndroidManifest.xml');
  var xml = await file.readAsString();
  if (!xml.contains('</activity>') || !xml.contains('<application')) {
    throw const FormatException('Flutter’s Android manifest no longer matches the expected template.');
  }
  xml = xml.replaceFirst('<application', '''<uses-permission android:name="android.permission.INTERNET" />
    <application''');
  xml = xml.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="TaskFlow"');
  xml = xml.replaceFirst('</activity>', '''    <meta-data android:name="flutter_deeplinking_enabled" android:value="false" />
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="$_scheme" android:host="$_host" />
            </intent-filter>
        </activity>''');
  await file.writeAsString(xml);

  final debug = File('${app.path}/android/app/src/debug/AndroidManifest.xml');
  final debugXml = await debug.readAsString();
  await debug.writeAsString(debugXml.replaceFirst('</manifest>', '''    <application android:usesCleartextTraffic="true" />
</manifest>'''));
}

Future<void> _configureIos(Directory app) async {
  final plist = File('${app.path}/ios/Runner/Info.plist');
  var xml = await plist.readAsString();
  if (!xml.contains('<dict>')) throw const FormatException('Could not configure the iOS runner.');
  xml = xml.replaceFirst(RegExp(r'(<key>CFBundleDisplayName</key>\s*)<string>[^<]*</string>'),
    '<key>CFBundleDisplayName</key>\n\t<string>TaskFlow</string>');
  await plist.writeAsString(xml.replaceFirst('<dict>', '''<dict>
	<key>FlutterDeepLinkingEnabled</key>
	<false/>
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLSchemes</key>
			<array><string>$_scheme</string></array>
		</dict>
	</array>'''));
}
