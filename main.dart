import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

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
    title: 'Free Trial Reminder',
    debugShowCheckedModeBanner: false,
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

String formatDate(BuildContext c, DateTime d) =>
    '${MaterialLocalizations.of(c).formatMediumDate(d)}, ${TimeOfDay.fromDateTime(d).format(c)}';

class _HomePageState extends State<HomePage> {
  List<Map<String, dynamic>> items = [];
  bool _adsReady = false;

  @override
  void initState() {
    super.initState();
    load();
    UnityAds.init(
      gameId: '800560315',
      testMode: false,
      onComplete: () {
        if (mounted) setState(() => _adsReady = true);
      },
    );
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

  Future<void> openForm([Map<String, dynamic>? item]) async {
    final data = await showModalBottomSheet<(String, DateTime)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => TrialForm(item: item),
    );
    if (data == null || !mounted) return;
    final (title, end) = data;
    final id = item?['id'] as int? ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await notifications.cancel(id: id);
    final remindAt = end.subtract(const Duration(hours: 24));
    var result = 'Saved. We will remind you 24 hours before it ends.';

    if (remindAt.isBefore(DateTime.now())) {
      result = 'Saved, but less than 24 hours are left, so no reminder was set';
    } else if (!await askPermission()) {
      result = 'Saved, but notifications are turned off';
    } else {
      await notifications.zonedSchedule(
        id: id,
        title: '$title free trial',
        body: 'Your $title free trial ends in 24 hours',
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
      items.removeWhere((e) => e['id'] == id);
      items.add({'id': id, 'name': title, 'end': end.toIso8601String()});
      items.sort((a, b) => (a['end'] as String).compareTo(b['end'] as String));
    });
    await persist();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result)));
    }
  }

  Future<void> remove(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${item['name']}?'),
        content: const Text('Its reminder will also be cancelled.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await notifications.cancel(id: item['id'] as int);
    if (!mounted) return;
    setState(() => items.remove(item));
    await persist();
  }

  void showPrivacy() => showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Privacy policy'),
          content: const Text(
              'This app does not collect or share your data. Your trials are stored on your device and may be included in your device backup. Uninstalling the app removes them from the device.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('Close')),
          ],
        ),
      );

  Widget card(Map<String, dynamic> item) {
    final colors = Theme.of(context).colorScheme;
    final end = DateTime.parse(item['end'] as String);
    final left = end.difference(DateTime.now());
    final status = left.isNegative
        ? 'Ended'
        : left.inHours < 24
            ? 'Ends soon'
            : '${left.inDays} ${left.inDays == 1 ? 'day' : 'days'} left';
    final title = item['name'] as String;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        leading: CircleAvatar(
          backgroundColor: colors.primaryContainer,
          child: Text(title.characters.first.toUpperCase()),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('$status\n${formatDate(context, end)}',
            style: TextStyle(
                color: left.inHours < 24 ? colors.error : null)),
        isThreeLine: true,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit',
              onPressed: () => openForm(item)),
          IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete',
              onPressed: () => remove(item)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Free Trial Reminder'), actions: [
        IconButton(
            icon: const Icon(Icons.privacy_tip_outlined),
            tooltip: 'Privacy policy',
            onPressed: showPrivacy),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: openForm,
        icon: const Icon(Icons.add),
        label: const Text('Add trial'),
      ),
      bottomNavigationBar: _adsReady
          ? SafeArea(
              child: UnityBannerAd(
                placementId: 'BP_Banner_Android',
              ),
            )
          : const SizedBox.shrink(),
      body: items.isEmpty
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.notifications_active_outlined,
                    size: 72, color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 16),
                Text('No trials yet',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text('Add one and get reminded before you pay.'),
              ]),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [for (final item in items) card(item)],
            ),
    );
  }
}

class TrialForm extends StatefulWidget {
  const TrialForm({super.key, this.item});
  final Map<String, dynamic>? item;
  @override
  State<TrialForm> createState() => _TrialFormState();
}

class _TrialFormState extends State<TrialForm> {
  final name = TextEditingController();
  DateTime? date;
  TimeOfDay? time;
  String? error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (item == null) return;
    name.text = item['name'] as String;
    date = DateTime.parse(item['end'] as String);
    time = TimeOfDay.fromDateTime(date!);
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: date != null && !date!.isBefore(today) ? date! : today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 1825)),
    );
    if (picked != null) setState(() => date = picked);
  }

  Future<void> pickTime() async {
    final picked = await showTimePicker(
        context: context, initialTime: time ?? TimeOfDay.now());
    if (picked != null) setState(() => time = picked);
  }

  void submit() {
    final title = name.text.trim();
    if (title.isEmpty || date == null || time == null) {
      setState(() => error = 'Please enter a name, date and time');
      return;
    }
    final end = DateTime(
        date!.year, date!.month, date!.day, time!.hour, time!.minute);
    if (end.isBefore(DateTime.now())) {
      setState(() => error = 'This time has already passed');
      return;
    }
    Navigator.pop(context, (title, end));
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.item == null ? 'Add trial' : 'Edit trial',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          TextField(
            controller: name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
                labelText: 'Subscription name', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: pickDate,
            icon: const Icon(Icons.calendar_today),
            label: Text(date == null
                ? 'Trial end date'
                : MaterialLocalizations.of(context).formatMediumDate(date!)),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: pickTime,
            icon: const Icon(Icons.access_time),
            label: Text(time == null ? 'Trial end time' : time!.format(context)),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(error!,
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 16),
          FilledButton(onPressed: submit, child: const Text('Save trial')),
        ],
      ),
    );
  }
}
