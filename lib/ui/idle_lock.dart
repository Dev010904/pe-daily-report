import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/auth.dart';
import 'theme.dart';
import 'widgets.dart';

/// PC website: when nobody has used the mouse or keyboard for [after], the
/// screen locks and asks for the password again, so a PC left open at the
/// office cannot be used by someone else. Whatever was open (even a half
/// typed entry) stays exactly as it was underneath and comes back after
/// the password.
class IdleLock extends StatefulWidget {
  final AuthService auth;
  final GlobalKey<NavigatorState> navigator;
  final Duration after;
  final bool enabled;
  final Widget child;

  /// The time now (tests pass their own clock).
  final DateTime Function() clock;

  const IdleLock({
    super.key,
    required this.auth,
    required this.navigator,
    required this.after,
    required this.enabled,
    required this.child,
    this.clock = DateTime.now,
  });

  @override
  State<IdleLock> createState() => _IdleLockState();
}

class _IdleLockState extends State<IdleLock> {
  late DateTime _last = widget.clock();
  Timer? _timer;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    final every = widget.after < const Duration(seconds: 90)
        ? const Duration(seconds: 1)
        : const Duration(seconds: 20);
    _timer = Timer.periodic(every, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (widget.enabled) HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Any key counts as use; the key itself goes on as normal.
  bool _onKey(KeyEvent e) {
    _used();
    return false;
  }

  void _used() {
    if (!_locked) _last = widget.clock();
  }

  void _check() {
    if (_locked) return;
    if (!widget.auth.signedIn) {
      _last = widget.clock(); // the login page counts as fresh
      return;
    }
    if (widget.clock().difference(_last) >= widget.after) _lock();
  }

  Future<void> _lock() async {
    final nav = widget.navigator.currentState;
    if (nav == null) return;
    _locked = true;
    // A page of its own on top: the pages below keep their state and get
    // no keys or clicks until it is gone.
    await nav.push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) =>
            LockPage(auth: widget.auth, minutes: widget.after.inMinutes),
      ),
    );
    _locked = false;
    _last = widget.clock();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _used(),
      onPointerMove: (_) => _used(),
      onPointerHover: (_) => _used(),
      onPointerSignal: (_) => _used(),
      child: widget.child,
    );
  }
}

/// "Locked": type the password to go on, or log out.
class LockPage extends StatefulWidget {
  final AuthService auth;
  final int minutes;
  const LockPage({super.key, required this.auth, required this.minutes});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  final _password = TextEditingController();
  final _node = FocusNode(debugLabel: 'lockPassword');
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    _node.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final user = widget.auth.username;
    if (_busy) return;
    if (user == null) {
      await widget.auth.signOut();
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = 'Type your password.');
      _node.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.auth.signIn(user, _password.text);
      if (mounted) Navigator.of(context).pop();
    } on AuthFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
        _password.clear();
      });
      _node.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not check the password: $e';
      });
      _node.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mins = widget.minutes;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.navy,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: LogoBadge(size: 64)),
                      const SizedBox(height: 14),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.lock, color: AppColors.navy),
                          SizedBox(width: 8),
                          Text(
                            'Locked',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                              color: AppColors.navy,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Nobody used Daily Report for '
                        '${mins >= 1 ? '$mins minutes' : 'a while'}, so it '
                        'was locked. Type the password to go on - '
                        'everything is kept as it was.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 15),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.auth.username ?? '',
                        key: const Key('lockUser'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('lockPassword'),
                        controller: _password,
                        focusNode: _node,
                        autofocus: true,
                        obscureText: true,
                        enabled: !_busy,
                        style: const TextStyle(fontSize: 18),
                        decoration: InputDecoration(
                          labelText: 'Password',
                          errorText: _error,
                        ),
                        onSubmitted: (_) => _unlock(),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        key: const Key('unlockButton'),
                        onPressed: _busy ? null : _unlock,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Unlock  (Enter)',
                                style: TextStyle(fontSize: 17),
                              ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        key: const Key('lockLogout'),
                        onPressed: _busy ? null : () => widget.auth.signOut(),
                        child: const Text('Log out'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
