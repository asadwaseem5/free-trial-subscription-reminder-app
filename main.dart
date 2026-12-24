import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

final notifications = FlutterLocalNotificationsPlugin();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  final zone = await FlutterTimezone.getLocalTimezone();
  tz.setLocalLocation(tz.getLocation(zone.identifier));
  await notifications.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    ),
  );
  runApp(MaterialApp(
    title: 'Trial Reminder',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF00695C)),
    darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF00695C), brightness: Brightness.dark),
    home: const HomePage(),
  ));
}

Future<bool> askPermission() async {
  final android = notifications.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  if (android != null) {
    return await android.requestNotificationsPermission() ?? false;
  }
  final ios = notifications.resolvePlatformSpecificImplementation<
      IOSFlutterLocalNotificationsPlugin>();
  return await ios?.requestPermissions(alert: true, badge: true, sound: true) ??
      false;
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final name = TextEditingController();
  DateTime? date;
  TimeOfDay? time;
  List<Map<String, dynamic>> items = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('items');
    if (raw == null || !mounted) return;
    setState(() => items = List<Map<String, dynamic>>.from(jsonDecode(raw)));
  }

  Future<void> persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('items', jsonEncode(items));
  }

  void message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  String format(DateTime d) =>
      '${d.day}/${d.month}/${d.year}, ${TimeOfDay.fromDateTime(d).format(context)}';

  Future<void> save() async {
    final title = name.text.trim();
    if (title.isEmpty || date == null || time == null) {
      message('Naam, date aur time teeno daalein');
      return;
    }
    final end = DateTime(
        date!.year, date!.month, date!.day, time!.hour, time!.minute);
    if (end.isBefore(DateTime.now())) {
      message('Yeh waqt guzar chuka hai');
      return;
    }
    final id = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final remindAt = end.subtract(const Duration(hours: 24));
    var result = 'Save ho gaya. Reminder: ${format(remindAt)}';

    if (remindAt.isBefore(DateTime.now())) {
      result = 'Save ho gaya, lekin 24 ghante se kam baqi hain, reminder nahi lagega';
    } else if (!await askPermission()) {
      result = 'Save ho gaya, lekin notification ki ijazat band hai';
    } else {
      await notifications.zonedSchedule(
        id: id,
        title: '$title free trial',
        body: 'Aap ki $title ki free trial subscription khatam hone mein 24 ghante reh gaye hain',
        scheduledDate: tz.TZDateTime.from(remindAt, tz.local),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('trials', 'Trial reminders',
              importance: Importance.high, priority: Priority.high),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }

    if (!mounted) return;
    setState(() {
      items.add({'id': id, 'name': title, 'end': end.toIso8601String()});
      name.clear();
      date = null;
      time = null;
    });
    await persist();
    if (mounted) message(result);
  }

  Future<void> remove(int index) async {
    await notifications.cancel(id: items[index]['id'] as int);
    setState(() => items.removeAt(index));
    await persist();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trial Reminder')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: name,
            decoration: const InputDecoration(
                labelText: 'Subscription ka naam (Netflix, gym)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today),
            label: Text(date == null
                ? 'Trial khatam hone ki date'
                : '${date!.day}/${date!.month}/${date!.year}'),
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: date ?? DateTime.now(),
                firstDate: DateTime.now(),
                lastDate: DateTime.now().add(const Duration(days: 730)),
              );
              if (picked != null) setState(() => date = picked);
            },
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.access_time),
            label: Text(time == null ? 'Time' : time!.format(context)),
            onPressed: () async {
              final picked = await showTimePicker(
                  context: context, initialTime: time ?? TimeOfDay.now());
              if (picked != null) setState(() => time = picked);
            },
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: save, child: const Text('Save trial')),
          const SizedBox(height: 24),
          if (items.isEmpty) const Text('Abhi koi trial save nahi hai.'),
          for (var i = 0; i < items.length; i++)
            ListTile(
              title: Text(items[i]['name'] as String),
              subtitle: Text(
                  'Khatam: ${format(DateTime.parse(items[i]['end'] as String))}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete),
                tooltip: 'Delete',
                onPressed: () => remove(i),
              ),
            ),
        ],
      ),
    );
  }
}

