import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../constants/app_colors.dart';
import '../services/preference_service.dart';
import 'tactile_wrapper.dart';

class AppLockGate extends StatefulWidget {
  final Widget child;

  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  final LocalAuthentication _auth = LocalAuthentication();

  bool _isLocked = false;
  bool _isAuthenticating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkLockOnStartup();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _lockIfEnabled();
    } else if (state == AppLifecycleState.resumed) {
      if (_isLocked && !_isAuthenticating) {
        _authenticate();
      }
    }
  }

  Future<void> _lockIfEnabled() async {
    final enabled = await PreferencesService.getBiometricEnabled();
    if (enabled && mounted && !_isLocked) {
      setState(() => _isLocked = true);
    }
  }

  Future<void> _checkLockOnStartup() async {
    final enabled = await PreferencesService.getBiometricEnabled();
    if (enabled && mounted) {
      setState(() => _isLocked = true);
      _authenticate();
    }
  }

  Future<void> _authenticate() async {
    if (_isAuthenticating) return;
    _isAuthenticating = true;

    try {
      final isSupported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;

      // Graceful fallback: if device lock was removed in phone settings
      if (!isSupported && !canCheck) {
        await PreferencesService.setBiometricEnabled(false);
        if (mounted) setState(() => _isLocked = false);
        return;
      }

      final authenticated = await _auth.authenticate(
        localizedReason: 'Unlock to access your expense records',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );

      if (authenticated && mounted) {
        setState(() => _isLocked = false);
      }
    } catch (_) {
      // Kept locked on user cancel or biometric scan failure
    } finally {
      _isAuthenticating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Stack(
      children: [
        widget.child,
        if (_isLocked)
          Positioned.fill(
            child: Material(
              color: colors.background,
              child: SafeArea(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.hero.withValues(alpha: 0.12),
                        ),
                        child: Icon(
                          Icons.lock_rounded,
                          size: 48,
                          color: colors.hero,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        "App Locked",
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "Authentication required to continue",
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 32),
                      TactileWrapper(
                        enableHaptics: true,
                        onTap: _authenticate,
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeInOut,
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          decoration: BoxDecoration(
                            color: isActive ? colors.heroLight : colors.hero,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.fingerprint_rounded,
                                size: 20,
                                color: Colors.white,
                              ),
                              SizedBox(width: 8),
                              Text(
                                "Unlock",
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}