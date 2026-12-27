import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

typedef MenuItem = ({String id, String name, int price});
typedef DataRow = Map<String, dynamic>;

const _cream = Color(0xFFF7F4ED);
const _paper = Color(0xFFFFFDF8);
const _espresso = Color(0xFF241D17);
const _olive = Color(0xFF414B30);
const _terracotta = Color(0xFFA04431);
const _alertBackground = Color(0xFFF8E6DF);
const _border = Color(0xFFE1D9CC);

const _headingStyle = TextStyle(
  fontFamily: 'Georgia',
  fontFamilyFallback: ['Noto Serif', 'serif'],
  fontWeight: FontWeight.bold,
  color: _espresso,
);

final _cafeTheme = ThemeData(
  useMaterial3: true,
  scaffoldBackgroundColor: _cream,
  colorScheme: ColorScheme.fromSeed(
    seedColor: _olive,
    primary: _olive,
    onPrimary: _paper,
    surface: _paper,
    onSurface: _espresso,
  ),
  appBarTheme: AppBarThemeData(
    backgroundColor: _cream,
    foregroundColor: _espresso,
    surfaceTintColor: Colors.transparent,
    titleTextStyle: _headingStyle.copyWith(fontSize: 22),
  ),
  cardTheme: CardThemeData(
    color: _paper,
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 12),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: _border),
    ),
  ),
  dividerTheme: const DividerThemeData(color: _border),
  badgeTheme: const BadgeThemeData(
    backgroundColor: _terracotta,
    textColor: Colors.white,
  ),
  bottomSheetTheme: const BottomSheetThemeData(backgroundColor: _paper),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  ),
  inputDecorationTheme: InputDecorationThemeData(
    filled: true,
    fillColor: _paper,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _border),
    ),
  ),
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: const String.fromEnvironment('SUPABASE_URL'),
    publishableKey: const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
  );

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final url = Uri.base;
    final invite = kIsWeb ? Uri.tryParse(url.fragment) : null;
    final inviteToken = invite?.path == '/staff-invite'
        ? invite?.queryParameters['token_hash'] ?? ''
        : null;

    return MaterialApp(
      title: 'Restaurant Ordering',
      debugShowCheckedModeBanner: false,
      theme: _cafeTheme,
      home: kIsWeb
          ? MenuPage(
              linkedTable: int.tryParse(url.queryParameters['table'] ?? ''),
            )
          : const StaffPage(),
      routes: {'/staff': (context) => const StaffPage()},
      initialRoute: inviteToken == null ? null : url.fragment,
      onGenerateInitialRoutes: inviteToken == null
          ? null
          : (routeName) => [
              MaterialPageRoute<void>(
                settings: RouteSettings(name: routeName),
                builder: (context) => _InvitePasswordPage(token: inviteToken),
              ),
            ],
    );
  }
}

void _showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

class MenuPage extends StatefulWidget {
  const MenuPage({super.key, this.linkedTable});

  final int? linkedTable;

  @override
  State<MenuPage> createState() => _MenuPageState();
}

class _MenuPageState extends State<MenuPage> {
  final _client = Supabase.instance.client;
  final _cart = <String, int>{};

  List<MenuItem> _menu = [];
  bool _loading = true;
  bool _menuFailed = false;
  bool _placingOrder = false;
  bool _callingWaiter = false;
  String? _orderRequestId;
  int? _table;

  bool get _busy => _placingOrder || _callingWaiter;
  bool get _canEditCart => !_busy && _orderRequestId == null;

  int get _itemCount => _cart.values.fold(0, (sum, quantity) => sum + quantity);

  int get _total =>
      _menu.fold(0, (sum, item) => sum + item.price * (_cart[item.id] ?? 0));

  @override
  void initState() {
    super.initState();
    _loadMenu();
    _preselectLinkedTable();
  }

  Future<void> _loadMenu() async {
    setState(() {
      _loading = true;
      _menuFailed = false;
    });

    try {
      final rows = await _client
          .from('menu_items')
          .select('id, name, price')
          .order('display_order');

      if (!mounted) return;

      setState(() {
        _menu = rows
            .map<MenuItem>(
              (row) => (
                id: row['id'] as String,
                name: row['name'] as String,
                price: row['price'] as int,
              ),
            )
            .toList();
      });
    } catch (_) {
      if (mounted) setState(() => _menuFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _preselectLinkedTable() async {
    final number = widget.linkedTable;
    if (number == null || number < 1 || number > 2147483647) return;

    try {
      final row = await _client
          .from('restaurant_tables')
          .select('table_number')
          .eq('table_number', number)
          .maybeSingle();

      if (mounted && row != null && _table == null && !_busy) {
        setState(() => _table = number);
      }
    } catch (_) {
      // The customer can still choose a table from the cart.
    }
  }

  Future<List<int>> _loadTables() async {
    final rows = await _client
        .from('restaurant_tables')
        .select('table_number')
        .order('table_number');

    return rows.map((row) => row['table_number'] as int).toList();
  }

  Future<int?> _chooseTable() {
    var tableNumbers = _loadTables();

    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refreshDialog) => SimpleDialog(
          title: const Text('Choose your table'),
          children: [
            FutureBuilder<List<int>>(
              future: tableNumbers,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: LinearProgressIndicator(
                      semanticsLabel: 'Loading tables',
                    ),
                  );
                }

                final tables = snapshot.data ?? const <int>[];
                if (snapshot.hasError || tables.isEmpty) {
                  return SimpleDialogOption(
                    onPressed: () {
                      refreshDialog(() {
                        tableNumbers = _loadTables();
                      });
                    },
                    child: Text(
                      snapshot.hasError
                          ? 'Could not load tables. Retry'
                          : 'No tables available. Retry',
                    ),
                  );
                }

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final number in tables)
                      SimpleDialogOption(
                        onPressed: () => Navigator.of(context).pop(number),
                        child: Text('Table $number'),
                      ),
                  ],
                );
              },
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _ensureCustomerSession() async {
    if (_client.auth.currentSession == null) {
      await _client.auth.signInAnonymously();
    }
  }

  void _changeQuantity(String id, int change) {
    if (!_canEditCart) return;

    setState(() {
      final quantity = (_cart[id] ?? 0) + change;
      if (quantity <= 0) {
        _cart.remove(id);
      } else {
        _cart[id] = quantity;
      }
    });
  }

  Future<void> _placeOrder() async {
    final table = _table;
    if (table == null || _cart.isEmpty || _busy) return;

    setState(() => _placingOrder = true);
    String message;

    try {
      await _ensureCustomerSession();
      final requestId = _orderRequestId ??= const Uuid().v4();

      await _client.rpc(
        'place_order',
        params: {
          'p_table_number': table,
          'p_request_id': requestId,
          'p_items': Map<String, int>.of(_cart),
        },
      );

      _cart.clear();
      _orderRequestId = null;
      message = 'Order placed for Table $table.';
    } on PostgrestException catch (error) {
      if (error.code == '22023') {
        _orderRequestId = null;
        message = error.message;
      } else {
        message = 'Could not confirm the order. Open the cart and try again.';
      }
    } catch (_) {
      message = 'Could not confirm the order. Open the cart and try again.';
    }

    if (!mounted) return;
    setState(() => _placingOrder = false);
    _showMessage(context, message);
  }

  Future<void> _callWaiter() async {
    if (_busy) return;

    setState(() => _callingWaiter = true);
    final table = _table ?? await _chooseTable();

    if (!mounted) return;
    if (table == null) {
      setState(() => _callingWaiter = false);
      return;
    }

    setState(() => _table = table);
    String message;

    try {
      await _ensureCustomerSession();
      await _client.rpc('request_waiter', params: {'p_table_number': table});
      message = 'Waiter requested for Table $table.';
    } on PostgrestException catch (error) {
      message = error.code == '22023'
          ? error.message
          : 'Could not confirm the waiter request. Try again.';
    } catch (_) {
      message = 'Could not confirm the waiter request. Try again.';
    }

    if (!mounted) return;
    setState(() => _callingWaiter = false);
    _showMessage(context, message);
  }

  void _openCart() {
    if (_busy) return;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (sheetContext, refreshSheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text('Your cart', style: _headingStyle.copyWith(fontSize: 28)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.table_restaurant_outlined),
                title: const Text('Table number'),
                subtitle: Text(
                  _table == null ? 'Choose your table' : 'Table $_table',
                ),
                trailing: _canEditCart ? const Icon(Icons.chevron_right) : null,
                onTap: !_canEditCart
                    ? null
                    : () async {
                        final number = await _chooseTable();

                        if (number == null ||
                            !mounted ||
                            !sheetContext.mounted) {
                          return;
                        }
                        if (!_canEditCart) return;

                        setState(() => _table = number);
                        refreshSheet(() {});
                      },
              ),
              const Divider(),
              if (_cart.isEmpty) const Text('Your cart is empty.'),
              for (final item in _menu)
                if (_cart.containsKey(item.id))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.name),
                    subtitle: Text('Rs ${item.price * _cart[item.id]!}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Remove one ${item.name}',
                          onPressed: _canEditCart
                              ? () => refreshSheet(
                                  () => _changeQuantity(item.id, -1),
                                )
                              : null,
                          icon: const Icon(Icons.remove),
                        ),
                        Text('${_cart[item.id]}'),
                        IconButton(
                          tooltip: 'Add one ${item.name}',
                          onPressed: _canEditCart
                              ? () => refreshSheet(
                                  () => _changeQuantity(item.id, 1),
                                )
                              : null,
                          icon: const Icon(Icons.add),
                        ),
                      ],
                    ),
                  ),
              const Divider(),
              Text(
                'Total · Rs $_total',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _cart.isEmpty || _table == null
                    ? null
                    : () {
                        Navigator.of(sheetContext).pop();
                        _placeOrder();
                      },
                child: Text(
                  _orderRequestId == null ? 'Place order' : 'Retry order',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuCard(MenuItem item) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            _MenuPhoto(name: item.name),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text('Rs ${item.price}'),
                ],
              ),
            ),
            IconButton.filled(
              tooltip: 'Add ${item.name} to cart',
              onPressed: _canEditCart
                  ? () => _changeQuantity(item.id, 1)
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuActions() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: _paper,
        border: Border(top: BorderSide(color: _border)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _terracotta,
                    ),
                    onPressed: _busy ? null : _callWaiter,
                    icon: const Icon(Icons.notifications_none_rounded),
                    label: Text(
                      _callingWaiter ? 'Calling waiter…' : 'Call waiter',
                    ),
                  ),
                  if (_cart.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _busy ? null : _openCart,
                      child: Row(
                        children: [
                          const Expanded(child: Text('View cart')),
                          Text('Rs $_total'),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _table == null ? null : Text('Table $_table'),
        actions: [
          IconButton(
            tooltip: 'My orders',
            onPressed: _busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => const MyOrdersPage(),
                    ),
                  ),
            icon: const Icon(Icons.receipt_long_outlined),
          ),
          IconButton(
            tooltip: 'View cart',
            onPressed: _busy ? null : _openCart,
            icon: Badge.count(
              count: _itemCount,
              isLabelVisible: _itemCount > 0,
              child: const Icon(Icons.shopping_cart_outlined),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            children: [
              Text('Menu', style: _headingStyle.copyWith(fontSize: 46)),
              const SizedBox(height: 20),
              if (_placingOrder) const LinearProgressIndicator(),
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_menuFailed)
                TextButton(
                  onPressed: _loadMenu,
                  child: const Text('Could not load the menu. Retry'),
                )
              else if (_menu.isEmpty)
                const Text('No menu items available.')
              else
                for (final item in _menu) _menuCard(item),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _menuActions(),
    );
  }
}

class _MenuPhoto extends StatelessWidget {
  const _MenuPhoto({required this.name});

  final String name;

  static final _bytes = base64Decode(_menuPhotoData);
  static const _positions = {
    'latte': Alignment.topLeft,
    'cappuccino': Alignment.topRight,
    'chocolate brownie': Alignment.bottomLeft,
    'brownie': Alignment.bottomRight,
  };

  @override
  Widget build(BuildContext context) {
    final position = _positions[name.trim().toLowerCase()];
    const size = 74.0;

    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: position == null
            ? const ColoredBox(
                color: _cream,
                child: Center(
                  child: Icon(Icons.restaurant_outlined, color: _olive),
                ),
              )
            : OverflowBox(
                alignment: position,
                minWidth: size * 2,
                maxWidth: size * 2,
                minHeight: size * 2,
                maxHeight: size * 2,
                child: Image.memory(
                  _bytes,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                ),
              ),
      ),
    );
  }
}

class MyOrdersPage extends StatefulWidget {
  const MyOrdersPage({super.key});

  @override
  State<MyOrdersPage> createState() => _MyOrdersPageState();
}

class _MyOrdersPageState extends State<MyOrdersPage> {
  final _client = Supabase.instance.client;
  late Future<List<DataRow>> _orders;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _orders = _loadOrders();
  }

  Future<List<DataRow>> _loadOrders() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return [];

    return await _client
        .from('orders')
        .select(
          'id, table_number, status, revision, created_at, '
          'order_items(menu_item_id, name, quantity, unit_price)',
        )
        .eq('customer_id', userId)
        .order('created_at', ascending: false);
  }

  void _refresh() {
    setState(() {
      _orders = _loadOrders();
    });
  }

  Future<void> _changeItem(DataRow order, DataRow item, int quantity) async {
    if (_saving || quantity < 1) return;

    setState(() => _saving = true);
    String? errorMessage;

    try {
      await _client.rpc(
        'set_pending_item_quantity',
        params: {
          'p_order_id': order['id'],
          'p_menu_item_id': item['menu_item_id'],
          'p_quantity': quantity,
          'p_expected_revision': order['revision'],
        },
      );
    } on PostgrestException catch (error) {
      errorMessage = error.code == '22023'
          ? error.message
          : 'Could not confirm the change. Check the refreshed order.';
    } catch (_) {
      errorMessage = 'Could not confirm the change. Check the refreshed order.';
    }

    if (!mounted) return;
    setState(() {
      _saving = false;
      _orders = _loadOrders();
    });

    if (errorMessage != null) _showMessage(context, errorMessage);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My orders'),
        actions: [
          IconButton(
            tooltip: 'Refresh orders',
            onPressed: _saving ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: FutureBuilder<List<DataRow>>(
            future: _orders,
            builder: (context, snapshot) {
              if (_saving ||
                  snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: TextButton(
                    onPressed: _refresh,
                    child: const Text('Could not load orders. Retry'),
                  ),
                );
              }

              final orders = snapshot.data ?? const <DataRow>[];
              if (orders.isEmpty) {
                return const Center(child: Text('You have no orders yet.'));
              }

              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  for (final order in orders)
                    _OrderCard(
                      order: order,
                      onChangeQuantity: order['status'] == 'pending'
                          ? (item, quantity) =>
                                _changeItem(order, item, quantity)
                          : null,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    this.onChangeQuantity,
    this.actionLabel,
    this.onAction,
  });

  final DataRow order;
  final void Function(DataRow item, int quantity)? onChangeQuantity;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final status = order['status'] as String;
    final items = (order['order_items'] as List).cast<DataRow>();
    final total = items.fold<int>(
      0,
      (sum, item) =>
          sum + (item['quantity'] as int) * (item['unit_price'] as int),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Table ${order['table_number']}',
                    style: _headingStyle.copyWith(fontSize: 23),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: status == 'pending'
                        ? const Color(0xFFEFE4CB)
                        : const Color(0xFFE8EBDD),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Text(
                      '${status[0].toUpperCase()}${status.substring(1)}',
                      style: const TextStyle(
                        color: _olive,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const Divider(),
            for (final item in items) _itemRow(item),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Rs $total',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (actionLabel != null)
                  FilledButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _itemRow(DataRow item) {
    final quantity = item['quantity'] as int;
    final change = onChangeQuantity;

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text('$quantity × ${item['name']}'),
      subtitle: Text('Rs ${item['unit_price']} each'),
      trailing: change == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Remove one ${item['name']}',
                  onPressed: quantity > 1
                      ? () => change(item, quantity - 1)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                IconButton(
                  tooltip: 'Add one ${item['name']}',
                  onPressed: () => change(item, quantity + 1),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
    );
  }
}

class StaffPage extends StatefulWidget {
  const StaffPage({super.key});

  @override
  State<StaffPage> createState() => _StaffPageState();
}

class _StaffPageState extends State<StaffPage> {
  static const _orderActions = {
    'pending': (label: 'Accept order', next: 'accepted'),
    'accepted': (label: 'Start preparing', next: 'preparing'),
    'preparing': (label: 'Mark served', next: 'served'),
  };

  final _client = Supabase.instance.client;
  final _email = TextEditingController();
  final _password = TextEditingController();

  Future<List<DataRow>>? _orders;
  Future<List<DataRow>>? _waiterRequests;
  Timer? _timer;
  int _orderReads = 0;
  int _waiterReads = 0;
  bool _busy = true;
  bool _canInvite = false;
  String? _loginError;

  bool get _signedIn => _orders != null;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<bool> _hasStaffAccess() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;

    final row = await _client
        .from('staff_members')
        .select('user_id')
        .eq('user_id', userId)
        .maybeSingle();

    return row != null;
  }

  Future<void> _restoreSession() async {
    try {
      if (await _hasStaffAccess() && mounted) _openDashboard();
    } catch (_) {
      _loginError = 'Could not check staff access. Sign in to try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    if (_busy) return;
    final email = _email.text.trim();
    final password = _password.text;

    if (email.isEmpty || password.isEmpty) {
      setState(() => _loginError = 'Enter your staff email and password.');
      return;
    }

    setState(() {
      _busy = true;
      _loginError = null;
    });

    try {
      await _client.auth.signInWithPassword(email: email, password: password);

      if (await _hasStaffAccess()) {
        if (mounted) {
          _password.clear();
          _openDashboard();
        }
      } else {
        await _client.auth.signOut();
        _loginError = 'This account does not have staff access.';
      }
    } on AuthException catch (error) {
      _loginError = error.message;
    } catch (_) {
      _loginError = 'Could not check staff access. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);

    try {
      await _client.auth.signOut();
      _timer?.cancel();
      _timer = null;
      _orders = null;
      _waiterRequests = null;
      _canInvite = false;
      _loginError = null;
    } catch (_) {
      if (mounted) _showMessage(context, 'Could not sign out. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<DataRow>> _loadOrders() async {
    _orderReads++;
    try {
      return await _client
          .from('orders')
          .select(
            'id, revision, table_number, status, created_at, '
            'order_items(name, quantity, unit_price)',
          )
          .inFilter('status', _orderActions.keys.toList())
          .order('created_at', ascending: false);
    } finally {
      _orderReads--;
    }
  }

  Future<List<DataRow>> _loadWaiterRequests() async {
    _waiterReads++;
    try {
      return await _client
          .from('waiter_requests')
          .select('id, table_number')
          .isFilter('handled_at', null)
          .order('created_at', ascending: true);
    } finally {
      _waiterReads--;
    }
  }

  void _loadDashboard() {
    _orders = _loadOrders();
    _waiterRequests = _loadWaiterRequests();
  }

  void _openDashboard() {
    _loadDashboard();
    _checkInvitePermission();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _busy || !_signedIn) return;

      final refreshOrders = _orderReads == 0;
      final refreshWaiter = _waiterReads == 0;
      if (!refreshOrders && !refreshWaiter) return;

      setState(() {
        if (refreshOrders) _orders = _loadOrders();
        if (refreshWaiter) _waiterRequests = _loadWaiterRequests();
      });
    });
  }

  void _refresh() => setState(_loadDashboard);

  Future<void> _runAction(
    String function,
    DataRow params,
    String success,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);

    String message;
    try {
      await _client.rpc(function, params: params);
      message = success;
    } on PostgrestException catch (error) {
      message = error.code == '22023'
          ? error.message
          : 'Could not confirm the update. Check the refreshed dashboard.';
    } catch (_) {
      message = 'Could not confirm the update. Check the refreshed dashboard.';
    }

    if (!mounted) return;
    setState(() {
      _loadDashboard();
      _busy = false;
    });
    _showMessage(context, message);
  }

  void _advanceOrder(DataRow order, String status) {
    final accepting = status == 'accepted';

    _runAction(accepting ? 'accept_order' : 'advance_order', {
      'p_order_id': order['id'],
      'p_expected_revision': order['revision'],
      if (!accepting) 'p_next_status': status,
    }, 'Table ${order['table_number']} updated.');
  }

  Future<void> _checkInvitePermission() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    try {
      final row = await _client
          .from('staff_invite_admins')
          .select('user_id')
          .eq('user_id', userId)
          .maybeSingle();

      if (mounted && _client.auth.currentUser?.id == userId) {
        setState(() => _canInvite = row != null);
      }
    } catch (_) {
      // The dashboard works before the invite permission has been configured.
    }
  }

  Future<void> _inviteStaff() async {
    if (!_canInvite || _busy) return;

    final formKey = GlobalKey<FormState>();
    var email = '';
    final recipient = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Invite staff'),
        content: Form(
          key: formKey,
          child: TextFormField(
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Staff email'),
            onChanged: (value) => email = value.trim(),
            validator: (value) {
              final address = value?.trim() ?? '';
              return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)
                  ? null
                  : 'Enter a valid email address.';
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(context).pop(email);
              }
            },
            child: const Text('Send invite'),
          ),
        ],
      ),
    );

    if (!mounted || recipient == null || _busy) return;
    setState(() => _busy = true);

    String message;
    try {
      final response = await _client.functions.invoke(
        'invite-staff',
        body: {'email': recipient},
      );
      final data = response.data;
      message = data is Map && data['message'] is String
          ? data['message'] as String
          : 'Staff invitation sent.';
    } on FunctionException catch (error) {
      final details = error.details;
      message = details is Map && details['message'] is String
          ? details['message'] as String
          : 'Could not send the invite. Try again.';
    } catch (_) {
      message = 'Could not reach the invite service. Try again.';
    }

    if (!mounted) return;
    setState(() => _busy = false);
    _showMessage(context, message);
  }

  Widget _loginForm() {
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Staff email'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  onSubmitted: (_) => _signIn(),
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _signIn, child: const Text('Sign in')),
                if (_loginError != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _loginError!,
                    style: const TextStyle(color: _terracotta),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _waiterCalls() {
    return FutureBuilder<List<DataRow>>(
      future: _waiterRequests,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: _refresh,
            child: const Text('Could not load waiter calls. Retry'),
          );
        }
        if (!snapshot.hasData) return const LinearProgressIndicator();

        final requests = snapshot.data!;
        if (requests.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Waiter calls', style: _headingStyle.copyWith(fontSize: 26)),
            const SizedBox(height: 10),
            for (final request in requests)
              Card(
                color: _alertBackground,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.notifications_active_outlined,
                            color: _terracotta,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Table ${request['table_number']}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: _terracotta,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => _runAction('handle_waiter_request', {
                            'p_request_id': request['id'],
                          }, 'Waiter call handled.'),
                          child: const Text('Mark handled'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }

  Widget _dashboard() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _waiterCalls(),
        Text('Active orders', style: _headingStyle.copyWith(fontSize: 28)),
        const SizedBox(height: 12),
        FutureBuilder<List<DataRow>>(
          future: _orders,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return TextButton(
                onPressed: _refresh,
                child: const Text('Could not load orders. Retry'),
              );
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();

            final orders = snapshot.data!;
            if (orders.isEmpty) return const Text('No active orders.');

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final order in orders) _staffOrderCard(order)],
            );
          },
        ),
      ],
    );
  }

  Widget _staffOrderCard(DataRow order) {
    final action = _orderActions[order['status']];

    return _OrderCard(
      order: order,
      actionLabel: action?.label,
      onAction: action == null ? null : () => _advanceOrder(order, action.next),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_signedIn ? 'Staff dashboard' : 'Staff login'),
        actions: [
          if (_signedIn) ...[
            if (_canInvite)
              IconButton(
                tooltip: 'Invite staff',
                onPressed: _busy ? null : _inviteStaff,
                icon: const Icon(Icons.person_add_alt_1_outlined),
              ),
            IconButton(
              tooltip: 'Refresh dashboard',
              onPressed: _busy ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: 'Sign out',
              onPressed: _busy ? null : _signOut,
              icon: const Icon(Icons.logout),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _signedIn ? 640 : 420),
            child: _busy
                ? const Center(child: CircularProgressIndicator())
                : _signedIn
                ? _dashboard()
                : _loginForm(),
          ),
        ),
      ),
    );
  }
}

class _InvitePasswordPage extends StatefulWidget {
  const _InvitePasswordPage({required this.token});

  final String token;

  @override
  State<_InvitePasswordPage> createState() => _InvitePasswordPageState();
}

class _InvitePasswordPageState extends State<_InvitePasswordPage> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  String? _verifiedUser;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final password = _password.text;

    if (password.isEmpty || password != _confirmation.text) {
      setState(() => _error = 'Enter the same password in both fields.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final auth = Supabase.instance.client.auth;

    try {
      if (_verifiedUser == null) {
        final result = await auth.verifyOTP(
          type: OtpType.invite,
          tokenHash: widget.token,
        );
        if (result.user == null || result.session == null) {
          throw const AuthException('The invitation could not be verified.');
        }
        _verifiedUser = result.user!.id;
      }

      if (auth.currentUser?.id != _verifiedUser) {
        throw const AuthException(
          'Your invite session changed. Request a new invite.',
        );
      }

      await auth.updateUser(UserAttributes(password: password));
      if (!mounted) return;

      SystemNavigator.routeInformationUpdated(
        uri: Uri(path: '/staff'),
        replace: true,
      );
      Navigator.of(context).pushReplacementNamed('/staff');
    } on AuthException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Could not save your password. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Set your password')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(20),
            children: [
              if (widget.token.isEmpty)
                const Text(
                  'This invite is incomplete. Ask the owner for a new link.',
                )
              else ...[
                TextField(
                  controller: _password,
                  enabled: !_saving,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New password'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmation,
                  enabled: !_saving,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm password',
                  ),
                  onSubmitted: (_) => _save(),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Set password'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: _terracotta)),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// Four built-in thumbnails in a square contact sheet.
const _menuPhotoData =
    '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';
