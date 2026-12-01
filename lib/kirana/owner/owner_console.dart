import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kirana_core/kirana_core.dart';

import '../util/labels.dart';
import '../widgets/common.dart';
import 'owner_feedback.dart';
import 'owner_notice.dart';
import 'owner_stats.dart';

/// Owner console: how many shops and people use Shop, which shops are waiting
/// to be erased, what people wrote as feedback, and a notice to all of them.
///
/// Opened by tapping the version in Shop's settings seven times. Hiding the
/// entry is a convenience, not the control: every read and write here is
/// allowed by firestore.rules only for an account with the `admin` custom
/// claim or an `admins/{uid}` record, which no app can grant. The console is
/// for one person, so its text is English only.
class OwnerConsoleScreen extends StatefulWidget {
  const OwnerConsoleScreen({super.key});

  @override
  State<OwnerConsoleScreen> createState() => _OwnerConsoleScreenState();
}

/// Whether the rules will treat [user] as an admin: the claim on a fresh
/// token, or an `admins/{uid}` record.
Future<bool> isOwnerAdmin(User user, FirebaseFirestore db) async {
  final token = await user.getIdTokenResult(true);
  if (token.claims?['admin'] == true) return true;
  try {
    final doc = await db
        .doc('admins/${user.uid}')
        .get(const GetOptions(source: Source.server));
    return doc.exists;
  } catch (e) {
    debugPrint('Admin record check failed: $e');
    return false;
  }
}

class _OwnerConsoleScreenState extends State<OwnerConsoleScreen> {
  late final SessionController _session;
  late Future<bool> _access;

  @override
  void initState() {
    super.initState();
    _session = context.session;
    _access = _check();
  }

  Future<bool> _check() async {
    final user = _session.user;
    return user != null && await isOwnerAdmin(user, _session.db);
  }

  void _checkAgain() => setState(() {
    _access = _check();
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _access,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Scaffold(
            appBar: AppBar(title: const Text('Owner console')),
            body: const LoadingState(),
          );
        }
        if (snapshot.data == true) return const _Dashboard();
        return _NoAccess(
          user: _session.user,
          failed: snapshot.hasError,
          onCheckAgain: _checkAgain,
        );
      },
    );
  }
}

class _NoAccess extends StatelessWidget {
  const _NoAccess({
    required this.user,
    required this.failed,
    required this.onCheckAgain,
  });

  final User? user;
  final bool failed;
  final VoidCallback onCheckAgain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uid = user?.uid ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Owner console')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                failed ? Icons.cloud_off_outlined : Icons.lock_outline,
                size: 56,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                failed
                    ? 'Could not check access. This needs the internet.'
                    : '${user?.email ?? 'This account'} is not an admin.',
                key: const Key('owner_no_access'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              if (!failed && uid.isNotEmpty) ...[
                const SizedBox(height: 8),
                SelectableText(
                  'Account id: $uid',
                  key: const Key('owner_uid'),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 20),
              OutlinedButton(
                key: const Key('owner_check_again'),
                onPressed: onCheckAgain,
                child: const Text('Check again'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything the console reads for its numbers, in three queries.
class OwnerData {
  const OwnerData({
    required this.shops,
    required this.userShops,
    required this.usage,
    required this.loadedAt,
  });

  /// Enough for years at this app's size, and it bounds a refresh's cost on
  /// the free plan: at most this many document reads per collection.
  static const limit = 5000;

  final List<ShopDoc> shops;

  /// Account id to shop id.
  final Map<String, String> userShops;
  final List<UsageRow> usage;
  final DateTime loadedAt;

  /// Read from the server, never the offline cache: stale counts would
  /// mislead, and admin data should not be kept on the phone longer than
  /// Firestore's cache already keeps it.
  static Future<OwnerData> load(FirebaseFirestore db) async {
    const server = GetOptions(source: Source.server);
    final (shops, users, usage) = await (
      db.collection('businesses').limit(limit).get(server),
      db.collection('users').limit(limit).get(server),
      db.collection('usage').limit(limit).get(server),
    ).wait;
    return OwnerData(
      shops: [for (final d in shops.docs) ShopDoc.fromMap(d.id, d.data())],
      userShops: {
        for (final d in users.docs)
          if (d.data()['businessId'] is String)
            d.id: d.data()['businessId'] as String,
      },
      usage: [for (final d in usage.docs) UsageRow.fromMap(d.id, d.data())],
      loadedAt: DateTime.now(),
    );
  }

  List<ShopRow> get rows =>
      shopRows(shops: shops, userShops: userShops, usage: usage);

  OwnerStats get stats => ownerStats(
    shops: shops,
    userShops: userShops,
    usage: usage,
    now: loadedAt,
  );

  /// The shop an account belongs to, for showing who sent feedback.
  String shopNameOf(String uid) {
    final id = userShops[uid];
    if (id == null) return '';
    for (final s in shops) {
      if (s.id == id) return s.name;
    }
    return '';
  }
}

class _Dashboard extends StatefulWidget {
  const _Dashboard();

  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> {
  late final FirebaseFirestore _db;
  late Future<OwnerData> _data;

  @override
  void initState() {
    super.initState();
    _db = context.session.db;
    _data = OwnerData.load(_db);
  }

  Future<void> _refresh() async {
    final next = OwnerData.load(_db);
    setState(() {
      _data = next;
    });
    try {
      await next;
    } catch (_) {
      // The tabs show the failure.
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Owner console'),
          actions: [
            IconButton(
              key: const Key('owner_refresh'),
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: _refresh,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Shops'),
              Tab(text: 'Notice'),
              Tab(text: 'Feedback'),
            ],
          ),
        ),
        body: FutureBuilder<OwnerData>(
          future: _data,
          builder: (context, snapshot) {
            final data = snapshot.data;
            final loading = snapshot.connectionState != ConnectionState.done;
            Widget numbers(Widget Function(OwnerData data) build) {
              if (loading) return const LoadingState();
              if (data == null) return _Problem(onRetry: _refresh);
              return RefreshIndicator(onRefresh: _refresh, child: build(data));
            }

            return TabBarView(
              children: [
                numbers((d) => _OverviewTab(data: d)),
                numbers((d) => _ShopsTab(data: d)),
                const OwnerNoticeTab(),
                OwnerFeedbackTab(shopNameOf: data?.shopNameOf),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Could not load. This needs the internet, and the security '
              'rules from this version have to be deployed.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.data});

  final OwnerData data;

  @override
  Widget build(BuildContext context) {
    final s = data.stats;
    final theme = Theme.of(context);
    return ListView(
      key: const Key('owner_overview'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        const SectionTitle('People'),
        TwoColumn(
          children: [
            StatTile(label: 'In a shop', value: '${s.users}'),
            StatTile(label: 'Opened today', value: '${s.activeToday}'),
            StatTile(label: 'Last 7 days', value: '${s.active7}'),
            StatTile(label: 'Last 30 days', value: '${s.active30}'),
          ],
        ),
        if (s.notReporting > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text(
              '${s.notReporting} of them have not opened a version that '
              'reports use yet.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SectionTitle('Shops'),
        TwoColumn(
          children: [
            StatTile(label: 'Shops', value: '${s.shops}'),
            StatTile(label: 'Used in 7 days', value: '${s.activeShops7}'),
            StatTile(label: 'New in 7 days', value: '${s.newShops7}'),
            StatTile(label: 'New in 30 days', value: '${s.newShops30}'),
          ],
        ),
        if (s.toErase > 0) ...[
          const SizedBox(height: 12),
          Card(
            key: const Key('owner_erase_card'),
            color: s.eraseDueSoon > 0
                ? KiranaColors.dues.withValues(alpha: 0.08)
                : null,
            child: ListTile(
              leading: Icon(
                Icons.delete_forever_outlined,
                color: s.eraseDueSoon > 0 ? KiranaColors.dues : null,
              ),
              title: Text(
                s.toErase == 1
                    ? '1 shop to erase'
                    : '${s.toErase} shops to erase',
              ),
              subtitle: Text(
                s.eraseOverdue > 0
                    ? '${s.eraseOverdue} past the 30 days promised'
                    : s.eraseDueSoon > 0
                    ? '${s.eraseDueSoon} due within 7 days'
                    : 'Owners deleted their accounts',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DefaultTabController.of(context).animateTo(1),
            ),
          ),
        ],
        const SectionTitle('New shops, last 14 days'),
        _Daily(days: s.newShopsByDay),
        _Split(title: 'App version', shares: s.versions),
        _Split(title: 'Platform', shares: s.platforms),
        _Split(title: 'Language', shares: s.languages),
        _Split(title: 'Shop size', shares: s.shopSizes),
        const SizedBox(height: 16),
        Text(
          'Read ${formatDateTime(data.loadedAt, 'en')}. Sales, customers, '
          'dues and UPI IDs are never read here.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// A bar per day, tallest for the busiest day.
class _Daily extends StatelessWidget {
  const _Daily({required this.days});

  final List<DayCount> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var most = 1;
    for (final d in days) {
      if (d.count > most) most = d.count;
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final d in days)
              Expanded(
                child: Column(
                  children: [
                    Text(
                      d.count == 0 ? '' : '${d.count}',
                      style: theme.textTheme.labelSmall,
                    ),
                    const SizedBox(height: 2),
                    Container(
                      height: 4 + 44 * d.count / most,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: d.count == 0
                            ? theme.colorScheme.surfaceContainerHighest
                            : theme.colorScheme.primary,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('${d.day.day}', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Split extends StatelessWidget {
  const _Split({required this.title, required this.shares});

  final String title;
  final List<Share> shares;

  @override
  Widget build(BuildContext context) {
    if (shares.isEmpty) return const SizedBox.shrink();
    var total = 0;
    for (final s in shares) {
      total += s.count;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
            child: Column(
              children: [
                for (final s in shares) ...[
                  LabelValue(s.label, '${s.count}'),
                  Bar(fraction: s.count / total),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

enum _ShopFilter { all, active, quiet, toErase }

class _ShopsTab extends StatefulWidget {
  const _ShopsTab({required this.data});

  final OwnerData data;

  @override
  State<_ShopsTab> createState() => _ShopsTabState();
}

class _ShopsTabState extends State<_ShopsTab>
    with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  late _ShopFilter _filter = widget.data.shops.any((s) => s.toErase)
      ? _ShopFilter.toErase
      : _ShopFilter.all;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(ShopRow r, DateTime now) {
    final seen = r.lastSeen;
    final keep = switch (_filter) {
      _ShopFilter.all => true,
      _ShopFilter.active => seen != null && daysBetween(seen, now) < 7,
      _ShopFilter.quiet =>
        !r.shop.toErase && (seen == null || daysBetween(seen, now) >= 30),
      _ShopFilter.toErase => r.shop.toErase,
    };
    final words = _search.text.trim().toLowerCase();
    return keep &&
        (words.isEmpty ||
            r.shop.name.toLowerCase().contains(words) ||
            r.shop.id.toLowerCase().contains(words));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final now = widget.data.loadedAt;
    final all = widget.data.rows;
    final rows = [
      for (final r in all)
        if (_matches(r, now)) r,
    ];
    // The erase queue reads soonest first; everything else, latest use first.
    if (_filter == _ShopFilter.toErase) {
      rows.sort(
        (a, b) => a.shop.daysLeft(now)!.compareTo(b.shop.daysLeft(now)!),
      );
    }
    Widget chip(_ShopFilter f, String label) => ChoiceChip(
      label: Text(label),
      selected: _filter == f,
      onSelected: (_) => setState(() => _filter = f),
    );
    return ListView(
      key: const Key('owner_shops'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        TextField(
          controller: _search,
          decoration: const InputDecoration(
            hintText: 'Shop name or id',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            chip(_ShopFilter.all, 'All ${all.length}'),
            chip(_ShopFilter.active, 'Used in 7 days'),
            chip(_ShopFilter.quiet, 'Quiet 30 days'),
            chip(
              _ShopFilter.toErase,
              'To erase ${all.where((r) => r.shop.toErase).length}',
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: Text('Nothing here.')),
          ),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ShopTile(row: r, now: now),
          ),
      ],
    );
  }
}

class _ShopTile extends StatelessWidget {
  const _ShopTile({required this.row, required this.now});

  final ShopRow row;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final shop = row.shop;
    final left = shop.daysLeft(now);
    final people = row.users == 1 ? '1 person' : '${row.users} people';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: ValueKey('owner_shop_${shop.id}'),
        title: Text(shop.name.isEmpty ? '(no name)' : shop.name),
        subtitle: Text(
          [
            people,
            row.lastSeen == null
                ? 'not opened yet'
                : 'opened ${seenAgo(row.lastSeen, now)}',
            if (row.versions.isNotEmpty) row.versions.first,
          ].join(' · '),
        ),
        trailing: left == null
            ? const Icon(Icons.chevron_right)
            : Flag(
                erasureLabel(left),
                color: left <= 7 ? KiranaColors.dues : KiranaColors.warning,
              ),
        onTap: () =>
            showSheet<void>(context, (_) => _ShopDetails(row: row, now: now)),
      ),
    );
  }
}

class _ShopDetails extends StatelessWidget {
  const _ShopDetails({required this.row, required this.now});

  final ShopRow row;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final shop = row.shop;
    final theme = Theme.of(context);
    final created = shop.createdAt;
    final requested = shop.deletionRequestedAt;
    final command = eraseCommand(shop.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          shop.name.isEmpty ? '(no name)' : shop.name,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        LabelValue('Shop id', shop.id),
        LabelValue(
          'Created',
          created == null ? 'unknown' : formatDate(created, 'en'),
        ),
        LabelValue('People', '${row.users}'),
        LabelValue('Last opened', seenAgo(row.lastSeen, now)),
        if (row.versions.isNotEmpty)
          LabelValue('Versions', row.versions.join(', ')),
        if (requested != null) ...[
          const Divider(height: 24),
          LabelValue(
            'Deletion asked',
            formatDate(requested, 'en'),
            color: KiranaColors.dues,
          ),
          LabelValue(
            'Erase by',
            '${formatDate(shop.eraseBy!, 'en')} '
                '(${erasureLabel(shop.daysLeft(now)!)})',
            color: KiranaColors.dues,
          ),
          const SizedBox(height: 8),
          Text(
            'Erasing is done from a computer, not from here. Follow '
            'docs/ACCOUNT_DELETION.md, then run:',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          SelectableText(
            command,
            key: const Key('owner_erase_command'),
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy command'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: command));
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ],
    );
  }
}
