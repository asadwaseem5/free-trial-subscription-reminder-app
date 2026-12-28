import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

final notifications = FlutterLocalNotificationsPlugin();

// false = real ads. Set to true while testing.
const adTestMode = false;
const gameId = '800560315';
const bannerId = 'BP_Banner_Android';

const interstitialId = 'BP_Interstitial_Android';

final adsReady = ValueNotifier(false);
bool interstitialLoaded = false;

void loadInterstitial() {
  UnityAds.load(
    placementId: interstitialId,
    onComplete: (_) => interstitialLoaded = true,
    onFailed: (_, __, ___) => interstitialLoaded = false,
  );
}

/// Shown after each newly added entry.
Future<void> maybeShowInterstitial() async {
  if (!interstitialLoaded) {
    if (adsReady.value) loadInterstitial();
    return;
  }
  // Let the user see the "Saved" message first.
  await Future.delayed(const Duration(seconds: 2));
  interstitialLoaded = false;
  UnityAds.showVideoAd(
    placementId: interstitialId,
    onComplete: (_) => loadInterstitial(),
    onSkipped: (_) => loadInterstitial(),
    onFailed: (_, __, ___) => loadInterstitial(),
  );
}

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
  UnityAds.init(
    gameId: gameId,
    testMode: adTestMode,
    onComplete: () {
      adsReady.value = true;
      loadInterstitial();
    },
    onFailed: (error, message) => debugPrint('Ads: $error $message'),
  );
  runApp(MaterialApp(
    title: 'Subscription Reminder',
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

typedef Item = Map<String, dynamic>;
const reminderChoices = {168: '7 days', 72: '3 days', 24: '1 day', 3: '3 hours'};
const currencies = ['\$', '€', '£', 'Rs', '₹', 'AED', 'SAR'];
const cycles = {'once': 'Trial only', 'month': 'Monthly', 'year': 'Yearly'};

String formatDate(BuildContext c, DateTime d) =>
    '${MaterialLocalizations.of(c).formatMediumDate(d)}, ${TimeOfDay.fromDateTime(d).format(c)}';

DateTime addMonths(DateTime d, int n) {
  final last = DateTime(d.year, d.month + n + 1, 0).day;
  return DateTime(d.year, d.month + n, d.day > last ? last : d.day, d.hour,
      d.minute);
}

/// Trial end, or the next renewal once the trial has ended.
DateTime nextDate(Item item, [int skip = 0]) {
  final end = DateTime.parse(item['end'] as String);
  final step = {'month': 1, 'year': 12}[item['cycle']];
  if (step == null) return end;
  var n = 0;
  while (!addMonths(end, n * step).isAfter(DateTime.now())) {
    n++;
  }
  return addMonths(end, (n + skip) * step);
}

Future<void> reschedule(List<Item> items) async {
  await notifications.cancelAll();
  final due = <(DateTime, String, String)>[];
  for (final item in items) {
    final hours = List<int>.from(item['remind'] as List? ?? [24]);
    final repeats = (item['cycle'] ?? 'once') == 'once' ? 1 : 3;
    for (var i = 0; i < repeats; i++) {
      final date = nextDate(item, i);
      for (final h in hours) {
        final at = date.subtract(Duration(hours: h));
        if (at.isAfter(DateTime.now())) {
          final note = item['note'] as String? ?? '';
          due.add((
            at,
            '${item['name']}: ${reminderChoices[h]} left',
            note.isEmpty ? 'Cancel now if you do not want to pay.' : note
          ));
        }
      }
    }
  }
  due.sort((a, b) => a.$1.compareTo(b.$1));
  var id = 0;
  for (final (at, title, text) in due.take(60)) {
    await notifications.zonedSchedule(
      id: id++,
      title: title,
      body: text,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails('trials', 'Trial reminders',
            importance: Importance.high, priority: Priority.high),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }
}

class _HomePageState extends State<HomePage> {
  List<Item> items = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('items');
    if (raw == null || !mounted) return;
    setState(() => items = List<Item>.from(jsonDecode(raw)));
    await reschedule(items);
  }

  Future<void> commit() async {
    items.sort((a, b) => nextDate(a).compareTo(nextDate(b)));
    setState(() {});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('items', jsonEncode(items));
    await reschedule(items);
  }

  Future<void> openForm([Item? item]) async {
    final data = await showModalBottomSheet<Item>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => TrialForm(item: item),
    );
    if (data == null) return;
    final allowed = await askPermission();
    if (item != null) items.remove(item);
    items.add(data);
    await commit();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(allowed
              ? 'Saved'
              : 'Saved, but notifications are turned off')));
      if (item == null) maybeShowInterstitial();
    }
  }

  Future<void> remove(Item item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${item['name']}?'),
        content: const Text('Its reminders will also be cancelled.'),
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
    items.remove(item);
    await commit();
  }

  void showPrivacy() => showDialog(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Privacy policy'),
          content: const Text(
              'This app shows ads from Unity Ads, which may collect device information such as the advertising ID. Your entries, prices and notes are not sent by us and are stored on your device and may be included in your device backup. Uninstalling the app removes them from the device.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('Close')),
          ],
        ),
      );

  double monthly(Item item) {
    final price = (item['price'] as num?)?.toDouble() ?? 0;
    return switch (item['cycle']) {
      'month' => price,
      'year' => price / 12,
      _ => 0,
    };
  }

  Widget card(Item item) {
    final date = nextDate(item);
    final left = date.difference(DateTime.now());
    final price = item['price'] as num?;
    final note = item['note'] as String? ?? '';
    final status = left.isNegative
        ? 'Ended'
        : left.inHours < 24
            ? 'Due soon'
            : '${left.inDays} days left';
    final lines = [
      '$status • ${cycles[item['cycle'] ?? 'once']}${price == null ? '' : ' • ${item['currency'] ?? ''} $price'}',
      formatDate(context, date),
      if (note.isNotEmpty) note,
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        title: Text(item['name'] as String,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(lines.join('\n')),
        onTap: () => openForm(item),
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
    final totals = <String, double>{};
    for (final i in items) {
      if (monthly(i) > 0) {
        final c = i['currency'] as String? ?? '';
        totals[c] = (totals[c] ?? 0) + monthly(i);
      }
    }
    String money(int months) => totals.isEmpty
        ? '0'
        : totals.entries
            .map((e) =>
                '${e.key} ${(e.value * months).toStringAsFixed(2)}'.trim())
            .join(' + ');
    return Scaffold(
      appBar: AppBar(title: const FittedBox(child: Text('Subscription Reminder')), actions: [
        IconButton(
            icon: const Icon(Icons.privacy_tip_outlined),
            tooltip: 'Privacy policy',
            onPressed: showPrivacy),
      ]),
      bottomNavigationBar: ValueListenableBuilder<bool>(
        valueListenable: adsReady,
        builder: (_, ready, __) => ready
            ? SafeArea(
                child: SizedBox(
                    height: 50,
                    child: Center(
                        child: UnityBannerAd(placementId: bannerId))))
            : const SizedBox.shrink(),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: openForm,
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: items.isEmpty
          ? const Center(child: Text('Add your first trial or subscription.'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: ListTile(
                    title: Text('Monthly cost: ${money(1)}'),
                    subtitle: Text(
                        'Yearly: ${money(12)} • ${items.length} tracked'),
                  ),
                ),
                const SizedBox(height: 8),
                for (final item in items) card(item),
              ],
            ),
    );
  }
}

class TrialForm extends StatefulWidget {
  const TrialForm({super.key, this.item});
  final Item? item;
  @override
  State<TrialForm> createState() => _TrialFormState();
}

class _TrialFormState extends State<TrialForm> {
  final name = TextEditingController();
  final price = TextEditingController();
  final note = TextEditingController();
  DateTime? date;
  TimeOfDay? time;
  String cycle = 'once';
  String currency = currencies.first;
  Set<int> remind = {24};
  String? error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (item == null) {
      SharedPreferences.getInstance().then((prefs) {
        final last = prefs.getString('currency');
        if (last != null && mounted) setState(() => currency = last);
      });
      return;
    }
    currency = item['currency'] as String? ?? currencies.first;
    name.text = item['name'] as String;
    price.text = item['price']?.toString() ?? '';
    note.text = item['note'] as String? ?? '';
    date = DateTime.parse(item['end'] as String);
    time = TimeOfDay.fromDateTime(date!);
    cycle = item['cycle'] as String? ?? 'once';
    remind = Set<int>.from(item['remind'] as List? ?? [24]);
  }

  @override
  void dispose() {
    name.dispose();
    price.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: date ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1825)),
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
    if (cycle == 'once' && end.isBefore(DateTime.now())) {
      setState(() => error = 'This time has already passed');
      return;
    }
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString('currency', currency));
    Navigator.pop<Item>(context, {
      'name': title,
      'end': end.toIso8601String(),
      'cycle': cycle,
      'price': double.tryParse(price.text.trim().replaceAll(',', '.')),
      'note': note.text.trim(),
      'currency': currency,
      'remind': remind.toList(),
    });
  }

  Widget field(TextEditingController c, String label, [TextInputType? type]) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: type,
          decoration: InputDecoration(
              labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field(name, 'Subscription name'),
          const Text('Currency'),
          Wrap(spacing: 8, children: [
            for (final c in currencies)
              ChoiceChip(
                label: Text(c),
                selected: currency == c,
                onSelected: (_) => setState(() => currency = c),
              ),
          ]),
          const SizedBox(height: 12),
          field(price, 'Price after trial (optional)',
              const TextInputType.numberWithOptions(decimal: true)),
          field(note, 'How to cancel / notes (optional)'),
          SegmentedButton<String>(
            segments: [
              for (final e in cycles.entries)
                ButtonSegment(value: e.key, label: Text(e.value))
            ],
            selected: {cycle},
            onSelectionChanged: (v) => setState(() => cycle = v.first),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: pickDate,
            icon: const Icon(Icons.calendar_today),
            label: Text(date == null
                ? 'Trial end / renewal date'
                : MaterialLocalizations.of(context).formatMediumDate(date!)),
          ),
          OutlinedButton.icon(
            onPressed: pickTime,
            icon: const Icon(Icons.access_time),
            label: Text(time == null ? 'Time' : time!.format(context)),
          ),
          const SizedBox(height: 8),
          const Text('Remind me before'),
          Wrap(spacing: 8, children: [
            for (final e in reminderChoices.entries)
              FilterChip(
                label: Text(e.value),
                selected: remind.contains(e.key),
                onSelected: (on) => setState(
                    () => on ? remind.add(e.key) : remind.remove(e.key)),
              ),
          ]),
          if (error != null)
            Text(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 12),
          FilledButton(onPressed: submit, child: const Text('Save')),
        ],
      ),
    );
  }
}
