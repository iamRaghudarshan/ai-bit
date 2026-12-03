import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_navigator.dart';
import '../../core/theme.dart';
import '../../data/network_service.dart';
import '../downloads_page.dart';

/// Whether the device has reported a total loss of connectivity. A harness
/// without a [NetworkService] is treated as online.
bool isOffline(BuildContext context, {bool listen = true}) {
  try {
    final network = listen
        ? context.watch<NetworkService>()
        : context.read<NetworkService>();
    return !network.isOnline;
  } on ProviderNotFoundException {
    return false;
  }
}

/// Calls [onReconnect] when the connection comes back after being lost, so
/// a page that went offline empty fills itself again, as YouTube's does.
class ReloadOnReconnect extends StatefulWidget {
  const ReloadOnReconnect({
    super.key,
    required this.onReconnect,
    required this.child,
  });

  final VoidCallback onReconnect;
  final Widget child;

  @override
  State<ReloadOnReconnect> createState() => _ReloadOnReconnectState();
}

class _ReloadOnReconnectState extends State<ReloadOnReconnect> {
  NetworkService? _network;
  bool _online = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    NetworkService? network;
    try {
      network = context.read<NetworkService>();
    } on ProviderNotFoundException {
      network = null;
    }
    if (identical(network, _network)) return;
    _network?.removeListener(_changed);
    _network = network?..addListener(_changed);
    _online = network?.isOnline ?? true;
  }

  void _changed() {
    final online = _network?.isOnline ?? true;
    final back = online && !_online;
    _online = online;
    if (back) widget.onReconnect();
  }

  @override
  void dispose() {
    _network?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// YouTube's offline page: "You're offline", Retry, and a way to the
/// downloads, which are the one thing that still plays.
class OfflineView extends StatelessWidget {
  const OfflineView({super.key, required this.onRetry, this.onDark = false});

  final VoidCallback onRetry;

  /// Drawn over the black Shorts page.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = onDark ? Colors.white : theme.colorScheme.onSurface;
    final sub = onDark ? Colors.white70 : AppColors.textSecondary(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 96, color: sub),
            const SizedBox(height: 20),
            Text(
              "You're offline",
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Check your connection',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: sub),
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: onDark ? Colors.white : fg,
                foregroundColor: onDark ? Colors.black : theme.colorScheme.surface,
                shape: const StadiumBorder(),
              ),
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
            const SizedBox(height: 8),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: onDark ? Colors.white : const Color(0xFF065FD4),
                shape: const StadiumBorder(),
              ),
              onPressed: () => pushContent(
                context,
                MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
              ),
              child: const Text('Go to downloads'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The strip YouTube shows above the bottom bar: dark "No connection" while
/// offline, then green "Back online" for a few seconds when it returns.
class ConnectionBar extends StatefulWidget {
  const ConnectionBar({super.key});

  @override
  State<ConnectionBar> createState() => _ConnectionBarState();
}

class _ConnectionBarState extends State<ConnectionBar> {
  NetworkService? _network;
  bool _offline = false;
  bool _backOnline = false;
  Timer? _hide;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    NetworkService? network;
    try {
      network = context.read<NetworkService>();
    } on ProviderNotFoundException {
      network = null;
    }
    if (identical(network, _network)) return;
    _network?.removeListener(_changed);
    _network = network?..addListener(_changed);
    _offline = !(network?.isOnline ?? true);
  }

  void _changed() {
    final offline = !(_network?.isOnline ?? true);
    if (offline == _offline) return;
    _hide?.cancel();
    setState(() {
      _backOnline = _offline && !offline;
      _offline = offline;
    });
    if (_backOnline) {
      _hide = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _backOnline = false);
      });
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _network?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final show = _offline || _backOnline;
    return IgnorePointer(
      child: AnimatedSlide(
        offset: show ? Offset.zero : const Offset(0, 1),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: show ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            color: _offline ? const Color(0xFF282828) : const Color(0xFF2BA640),
            child: Text(
              _offline ? 'No connection' : 'Back online',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
