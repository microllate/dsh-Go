import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../phone/android_shell_channel.dart';
import '../common/app_dialog.dart';
import '../phone/android_shell_page.dart';
import '../theme/theme.dart';

class ChatRootControl extends StatefulWidget {
  const ChatRootControl({super.key});

  @override
  State<ChatRootControl> createState() => _ChatRootControlState();
}

class _ChatRootControlState extends State<ChatRootControl> {
  static const _channel = AndroidShellChannel();
  final _status = ValueNotifier<AndroidShellStatus>(const AndroidShellStatus());
  final _busy = ValueNotifier<bool>(false);
  final _error = ValueNotifier<String?>(null);
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _reading = false;
  bool _popup = false;
  bool _refreshAgain = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume, onInactive: _pause, onPause: _pause);
    _resume();
  }

  void _resume() {
    unawaited(_refresh());
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) {
      if (_popup || (ModalRoute.of(context)?.isCurrent ?? true)) unawaited(_refresh());
    });
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _refresh() async {
    if (_reading) {
      _refreshAgain = true;
      return;
    }
    _reading = true;
    try {
      do {
        _refreshAgain = false;
        final next = await _channel.status();
        if (!mounted) return;
        final old = _status.value;
        if ((old.supported, old.backend, old.enabled, old.ready, old.reasonCode) !=
            (next.supported, next.backend, next.enabled, next.ready, next.reasonCode)) {
          _status.value = next;
        }
      } while (_refreshAgain);
    } finally {
      _reading = false;
    }
  }

  Future<void> _changeConnection({required bool disconnect}) async {
    if (_busy.value) return;
    _busy.value = true;
    _error.value = null;
    try {
      final current = await _channel.status();
      if (!mounted) return;
      if (!current.supported || !current.enabled || current.backend != AndroidShellBackend.root) {
        _error.value = current.reasonCode ?? 'notConnected';
      } else if (disconnect && current.ready) {
        final stopped = await _channel.stop();
        if (mounted && !stopped) _error.value = 'stopFailed';
      } else if (!disconnect && !current.ready) {
        final result = await _channel.connect();
        if (mounted && !result.ok) _error.value = result.errorCode ?? 'invalidResponse';
      }
      if (mounted) await _refresh();
    } finally {
      if (mounted) _busy.value = false;
    }
  }

  String _label(L10n l10n, AndroidShellStatus status) => _busy.value
      ? l10n.chatConnecting
      : status.ready && status.backend == AndroidShellBackend.root
      ? l10n.androidShellReady
      : l10n.phoneDndStateDisconnected;

  Future<void> _open() async {
    if (_popup) return;
    _popup = true;
    if (!_busy.value) _error.value = null;
    unawaited(_refresh());
    try {
      final settings = await showAppDialog<bool>(
        context: context,
        builder: (dialog) => ListenableBuilder(
          listenable: Listenable.merge([_status, _busy, _error]),
          builder: (_, _) {
            final l10n = dialog.l10n;
            final status = _status.value;
            final busy = _busy.value;
            final rootSelected = status.backend == AndroidShellBackend.root;
            final connected = rootSelected && status.ready;
            final error = _error.value ?? (connected ? null : status.reasonCode);
            return AlertDialog(
              title: const Text('Root'),
              content: Text(
                busy
                    ? _label(l10n, status)
                    : error != null
                    ? androidShellErrorText(l10n, error)
                    : _label(l10n, status),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(dialog).pop(), child: Text(l10n.commonClose)),
                if (!busy && status.supported && rootSelected && status.enabled)
                  TextButton(
                    onPressed: () => unawaited(_changeConnection(disconnect: connected)),
                    child: Text(connected ? l10n.androidShellStop : l10n.phonePrivilegedRootPrepare),
                  ),
                if (!busy && (!rootSelected || !status.enabled))
                  TextButton(onPressed: () => Navigator.of(dialog).pop(true), child: Text(l10n.commonSettings)),
              ],
            );
          },
        ),
      );
      if (settings == true && mounted) {
        await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const AndroidShellPage()));
      }
    } finally {
      _popup = false;
      if (mounted) unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _pause();
    _lifecycle.dispose();
    _status.dispose();
    _busy.dispose();
    _error.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_status, _busy]),
    builder: (context, _) {
      final status = _status.value;
      if (!status.supported || status.backend != AndroidShellBackend.root) return const SizedBox.shrink();
      final label = _label(context.l10n, status);
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Tooltip(
          message: 'Root · $label',
          child: GlassSurface(
            key: const ValueKey('chat-root-control'),
            tier: GlassTier.chrome,
            stadium: true,
            grouped: true,
            onTap: _open,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Root', maxLines: 1, style: theme.textTheme.labelMedium),
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
