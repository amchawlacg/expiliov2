import 'dart:io' show Platform;
import 'package:expilio_v2/constants/app_colors.dart';
import 'package:expilio_v2/screens/main_screen.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/sync_service.dart';
import '../widgets/tactile_wrapper.dart';

import 'package:expilio_v2/main.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final AuthService _authService = AuthService();
  bool _isLoading = false;

  // Hover colors: red for Google, green for Apple
  static const Color googleHoverColor = Color(0xffF1F3F5);
  static const Color appleHoverColor = Color(0xff212529);

  // Clean Palette (No Navy)
  static const Color accentPeriwinkle = Color(0xFF5B6DF6);
  static const Color backgroundLight = Color(0xFFFFFFFF);
  static const Color borderGrey = Color(0xFFD1D5DB);
  static const Color textDark = Color(0xFF1F2937);
  static const Color textMuted = Color(0xFF64748B);

  Future<void> _handleGoogleSignIn() async {
    setState(() => _isLoading = true);
    logAuthDebug('Google sign-in tapped');
    try {
      final result = await _authService.signInWithGoogle();
      logAuthDebug('Google signInWithGoogle returned uid=${result?.user?.uid}');
      if (!mounted || result == null) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainScreen()),
        (route) => false,
      );
    } catch (e, st) {
      logErrorOnScreen('GoogleSignIn', e, st);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Google Sign-In failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
  
  Future<void> _handleAppleSignIn() async {
    setState(() => _isLoading = true);
    try {
      final result = await _authService.signInWithApple();
      if (!mounted || result == null) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainScreen()),
        (route) => false,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Apple Sign-In failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(height: 16),

                  // Refined Title
                  const Text(
                    'Welcome to Expillio',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: textDark,
                    ),
                  ),

                  const SizedBox(height: 28),

                  // Compact Logo + Better-Proportioned Description Row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Hero(
                        tag: 'auth_logo',
                        child: Image.asset(
                          'assets/icons/logo2.png',
                          width: 84,
                          fit: BoxFit.contain,
                        ),
                      ),
                      const SizedBox(width: 16),
                      const Expanded(
                        child: Text(
                          'Sign in to back up your expenses, split bills with friends, and sync seamlessly across all your devices.',
                          textAlign: TextAlign.left,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            color: textMuted,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 44),

                  // Action Buttons or Horizontal Loading Bar
                  ValueListenableBuilder<bool>(
                    valueListenable: SyncService.isInitialHydrating,
                    builder: (context, isHydrating, _) {
                      final showProgress =
                          _isLoading ||
                          isHydrating ||
                          AuthService.isPostSignInRunning.value;

                      if (showProgress) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 28.0,
                            horizontal: 24.0,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  minHeight: 6,
                                  backgroundColor: accentPeriwinkle.withValues(
                                    alpha: 0.15,
                                  ),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                        accentPeriwinkle,
                                      ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Restoring your workspace...',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: textMuted,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Google Sign-In
                          TactileWrapper(
                            enableHaptics: true,
                            onTap: _handleGoogleSignIn,
                            builder: (context, isActive) => AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              height: 44,
                              decoration: BoxDecoration(
                                color: isActive
                                    ? googleHoverColor
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: isActive
                                      ? googleHoverColor
                                      : borderGrey,
                                  width: 1.2,
                                ),
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        left: 10.0,
                                      ),
                                      child: Image.asset(
                                        'assets/icons/google.png',
                                        height: 22,
                                        width: 22,
                                      ),
                                    ),
                                  ),
                                  const Text(
                                    'Sign in with Google',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.2,
                                      color: textDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Apple Sign-In
                          if (showApple) ...[
                            const SizedBox(height: 14),
                            TactileWrapper(
                              enableHaptics: true,
                              onTap: _handleAppleSignIn,
                              builder: (context, isActive) => AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                height: 44,
                                decoration: BoxDecoration(
                                  color: isActive
                                      ? appleHoverColor
                                      : Colors.black,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          left: 10.0,
                                        ),
                                        child: Image.asset(
                                          'assets/icons/apple.png',
                                          height: 22,
                                          width: 22,
                                          color: Colors.white,
                                          colorBlendMode: BlendMode.srcIn,
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      'Sign in with Apple',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 0.2,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),

                  ValueListenableBuilder<List<String>>(
                    valueListenable: debugAuthLogs,
                    builder: (context, logs, _) {
                      if (logs.isEmpty) return const SizedBox.shrink();
                      return Container(
                        margin: const EdgeInsets.only(top: 16),
                        padding: const EdgeInsets.all(10),
                        constraints: const BoxConstraints(maxHeight: 180),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          border: Border.all(color: const Color(0xFFF43F5E)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            logs.join('\n'),
                            style: const TextStyle(fontSize: 11, color: Color(0xFF881337)),
                          ),
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
