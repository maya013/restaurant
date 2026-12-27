import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StaffPage extends StatefulWidget {
  const StaffPage({super.key});

  @override
  State<StaffPage> createState() => _StaffPageState();
}

class _StaffPageState extends State<StaffPage> {
  static const _orderActions = {
    'pending': (label: 'Accept', nextStatus: 'accepted'),
    'accepted': (label: 'Start preparing', nextStatus: 'preparing'),
    'preparing': (label: 'Mark served', nextStatus: 'served'),
  };

  final _client = Supabase.instance.client;
  final _email = TextEditingController();
  final _password = TextEditingController();

  Future<List<Map<String, dynamic>>>? _orders;
  Future<List<Map<String, dynamic>>>? _waiterRequests;
  Timer? _dashboardTimer;
  int _orderQueriesInProgress = 0;
  int _waiterQueriesInProgress = 0;
  bool _busy = true;
  String? _loginError;

  @override
  void initState() {
    super.initState();
    _restoreStaffSession();
  }

  @override
  void dispose() {
    _dashboardTimer?.cancel();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<bool> _hasStaffAccess() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return false;

    final membership = await _client
        .from('staff_members')
        .select('user_id')
        .eq('user_id', userId)
        .maybeSingle();

    return membership != null;
  }

  Future<List<Map<String, dynamic>>> _loadOrders() async {
    _orderQueriesInProgress++;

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
      _orderQueriesInProgress--;
    }
  }

  Future<List<Map<String, dynamic>>> _loadWaiterRequests() async {
    _waiterQueriesInProgress++;

    try {
      return await _client
          .from('waiter_requests')
          .select('id, table_number')
          .isFilter('handled_at', null)
          .order('created_at', ascending: true);
    } finally {
      _waiterQueriesInProgress--;
    }
  }

  void _loadDashboard() {
    _orders = _loadOrders();
    _waiterRequests = _loadWaiterRequests();
  }

  void _refreshDashboard() {
    setState(_loadDashboard);
  }

  void _openDashboard() {
    _loadDashboard();
    _dashboardTimer?.cancel();

    _dashboardTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _busy || _orders == null) return;

      final checkOrders = _orderQueriesInProgress == 0;
      final checkRequests = _waiterQueriesInProgress == 0;
      if (!checkOrders && !checkRequests) return;

      setState(() {
        if (checkOrders) _orders = _loadOrders();
        if (checkRequests) _waiterRequests = _loadWaiterRequests();
      });
    });
  }

  Future<void> _restoreStaffSession() async {
    try {
      final hasAccess = await _hasStaffAccess();
      if (!mounted) return;

      if (hasAccess) _openDashboard();
    } catch (error) {
      debugPrint('Staff session check failed: $error');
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

      final hasAccess = await _hasStaffAccess();

      if (!hasAccess) {
        await _client.auth.signOut();
        _loginError = 'This account does not have staff access.';
      } else if (mounted) {
        _password.clear();
        _openDashboard();
      }
    } on AuthException catch (error) {
      _loginError = error.message;
    } catch (error) {
      debugPrint('Staff sign-in failed: $error');
      _loginError = 'Could not check staff access. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);

    try {
      await _client.auth.signOut();
      _dashboardTimer?.cancel();
      _dashboardTimer = null;
      _orders = null;
      _waiterRequests = null;
      _loginError = null;
    } catch (error) {
      debugPrint('Staff sign-out failed: $error');
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not sign out. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runAction(
    String functionName,
    Map<String, dynamic> params,
    String successMessage,
  ) async {
    if (_busy) return;

    setState(() => _busy = true);
    String message;

    try {
      await _client.rpc(functionName, params: params);
      message = successMessage;
    } on PostgrestException catch (error) {
      debugPrint('Staff action failed: $error');
      message = error.code == '22023'
          ? error.message
          : 'Could not confirm the update. Check the refreshed dashboard.';
    } catch (error) {
      debugPrint('Staff action failed: $error');
      message = 'Could not confirm the update. Check the refreshed dashboard.';
    }

    if (!mounted) return;

    setState(() {
      _loadDashboard();
      _busy = false;
    });

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  String _statusLabel(String status) {
    return status[0].toUpperCase() + status.substring(1);
  }

  Future<void> _updateOrder(Map<String, dynamic> order, String nextStatus) {
    final isAccepting = nextStatus == 'accepted';

    return _runAction(isAccepting ? 'accept_order' : 'advance_order', {
      'p_order_id': order['id'],
      'p_expected_revision': order['revision'],
      if (!isAccepting) 'p_next_status': nextStatus,
    }, 'Table ${order['table_number']} · ${_statusLabel(nextStatus)}');
  }

  Widget _buildLogin() {
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(24),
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
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _signIn(),
          decoration: const InputDecoration(labelText: 'Password'),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _signIn, child: const Text('Sign in')),
        if (_loginError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_loginError!),
          ),
      ],
    );
  }

  Widget _buildWaiterRequests() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _waiterRequests,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: _refreshDashboard,
            child: const Text('Could not load waiter requests. Retry'),
          );
        }

        if (!snapshot.hasData) {
          return const LinearProgressIndicator(
            semanticsLabel: 'Loading waiter requests',
          );
        }

        final requests = snapshot.data!;
        if (requests.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Waiter requests',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            for (final request in requests)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Table ${request['table_number']} needs assistance',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed: () => _runAction('handle_waiter_request', {
                          'p_request_id': request['id'],
                        }, 'Table ${request['table_number']} request handled.'),
                        child: const Text('Mark handled'),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 20),
          ],
        );
      },
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> order) {
    final status = order['status'] as String;
    final action = _orderActions[status];
    final items = (order['order_items'] as List).cast<Map<String, dynamic>>();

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
            Text(
              'Table ${order['table_number']} · ${_statusLabel(status)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Divider(),
            for (final item in items)
              Text('${item['quantity']} × ${item['name']}'),
            const SizedBox(height: 8),
            Text('Total · Rs $total'),
            if (action != null) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _updateOrder(order, action.nextStatus),
                child: Text(action.label),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDashboard() {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildWaiterRequests(),
                Text(
                  'Active orders',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: FutureBuilder<List<Map<String, dynamic>>>(
            future: _orders,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                return const SliverToBoxAdapter(
                  child: Center(child: CircularProgressIndicator()),
                );
              }

              if (snapshot.hasError) {
                return SliverToBoxAdapter(
                  child: TextButton(
                    onPressed: _refreshDashboard,
                    child: const Text('Could not load orders. Retry'),
                  ),
                );
              }

              final orders = snapshot.data ?? [];
              if (orders.isEmpty) {
                return const SliverToBoxAdapter(
                  child: Text('No active orders.'),
                );
              }

              return SliverList.builder(
                itemCount: orders.length,
                itemBuilder: (context, index) => _buildOrderCard(orders[index]),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _orders != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(signedIn ? 'Staff Dashboard' : 'Staff Login'),
        actions: [
          if (signedIn) ...[
            IconButton(
              tooltip: 'Refresh dashboard',
              onPressed: _busy ? null : _refreshDashboard,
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
            constraints: BoxConstraints(maxWidth: signedIn ? 640 : 420),
            child: _busy
                ? const Center(child: CircularProgressIndicator())
                : signedIn
                ? _buildDashboard()
                : _buildLogin(),
          ),
        ),
      ),
    );
  }
}
