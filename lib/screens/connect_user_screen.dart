import 'dart:async';
import 'dart:convert';

import 'package:expilio_v2/constants/env_config.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../constants/app_colors.dart';
import '../database/database_helper.dart';
import 'package:flutter/foundation.dart';

import '../widgets/app_snackbar.dart';
import '../widgets/tactile_wrapper.dart';

class ConnectUserScreen extends StatefulWidget {
  const ConnectUserScreen({super.key});

  @override
  State<ConnectUserScreen> createState() => _ConnectUserScreenState();
}

class _ConnectUserScreenState extends State<ConnectUserScreen>
    with WidgetsBindingObserver {
  final List<TextEditingController> _codeControllers = List.generate(
    6,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(6, (_) => FocusNode());

  // Scanner controller
  late final MobileScannerController _scannerController;
  bool _isProcessingScan = false;

  // Dynamic share code & timer state
  String _myShareCode = "------";
  String _rawShareCode = "";
  int _secondsRemaining = 300;
  Timer? _countdownTimer;
  bool _isFetchingCode = false;
  bool _isConnecting = false;

  final String _baseUrl = EnvConfig.baseUrl;

  String get _currentUserId =>
      FirebaseAuth.instance.currentUser?.uid ?? 'usr_test';

  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final isDesktop =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;

    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: isDesktop ? CameraFacing.front : CameraFacing.back,
      autoStart: false,
    );

    _generateNewCode();

    // 👇 ADD THIS BLOCK:
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scannerController.start();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTimer?.cancel();
    _scannerController.dispose();
    for (final c in _codeControllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    // On macOS desktop, do not trigger start() on lifecycle changes.
    // The MobileScanner widget handles initialization on its own.
    if (defaultTargetPlatform == TargetPlatform.macOS) return;

    if (state == AppLifecycleState.resumed) {
      Permission.camera.status.then((status) {
        if (status.isGranted && !_scannerController.value.isRunning) {
          _scannerController.start();
          if (mounted) setState(() {});
        }
      });
    }
  }

  String get _enteredCode => _codeControllers.map((c) => c.text.trim()).join();

  // --- Dynamic Code Generation ---
  Future<void> _generateNewCode() async {
    if (_isFetchingCode) return;
    setState(() => _isFetchingCode = true);

    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/share-code/generate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'user_id': _currentUserId}),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        _myShareCode = data['code'] ?? '------';
        _rawShareCode = data['raw_code'] ?? '';
        _startTimer(data['expires_in_seconds'] ?? 300);
      } else {
        throw Exception("Server rejected code generation");
      }
    } catch (_) {
      if (mounted) {
        context.showSnackBar(
          "Failed to generate code. Tap refresh to retry.",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isFetchingCode = false);
    }
  }

  void _startTimer(int seconds) {
    _countdownTimer?.cancel();
    _secondsRemaining = seconds;

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        timer.cancel();
        _generateNewCode(); // Auto-refresh upon 5-min expiry
      }
    });
  }

  String get _formattedTime {
    final minutes = (_secondsRemaining ~/ 60).toString().padLeft(2, '0');
    final seconds = (_secondsRemaining % 60).toString().padLeft(2, '0');
    return "$minutes:$seconds";
  }

  // --- Connect via Code API ---
  Future<void> _submitConnect() async {
    if (_enteredCode.length != 6 || _isConnecting) return;
    setState(() => _isConnecting = true);

    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/share-code/connect'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'user_id': _currentUserId, 'code': _enteredCode}),
      );

      final data = jsonDecode(res.body);

      if (res.statusCode == 200 && data['status'] == 'success') {
        final String connectedUserId = data['connected_user_id'];

        // Extract real name and avatar_id from the backend response
        final String originalName =
            (data['display_name'] as String?)?.trim().isNotEmpty == true
            ? data['display_name'].trim()
            : (data['name'] as String?)?.trim().isNotEmpty == true
            ? data['name'].trim()
            : 'Friend';

        final int? avatarId = data['avatar_id'] is int
            ? data['avatar_id'] as int
            : int.tryParse(data['avatar_id']?.toString() ?? '');

        final nowIso = DateTime.now().toIso8601String();

        // Upsert into SQLite contacts table using raw SQL conflict resolution
        final db = await DatabaseHelper.instance.database;
        await db.rawInsert(
          '''
          INSERT INTO contacts (id, user_id, original_name, custom_nickname, avatar_id, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            original_name = excluded.original_name,
            custom_nickname = excluded.custom_nickname,
            avatar_id = excluded.avatar_id,
            updated_at = excluded.updated_at
        ''',
          [
            connectedUserId,
            connectedUserId,
            originalName,
            originalName,
            avatarId,
            nowIso,
            nowIso,
          ],
        );

        if (mounted) {
          HapticFeedback.mediumImpact();
          context.showSnackBar(
            "Connected with $originalName!",
            type: SnackBarType.success,
          );
          Navigator.pop(context, true);
        }
      } else {
        final errorMsg = data['error'] ?? "Failed to connect with code";
        if (mounted) {
          context.showSnackBar(errorMsg, type: SnackBarType.error);
        }
      }
    } catch (_) {
      if (mounted) {
        context.showSnackBar(
          "Network error while connecting.",
          type: SnackBarType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isConnecting = false);
    }
  }

  void _fillCodeFromScan(String rawCode) {
    final clean = rawCode.replaceAll(RegExp(r'\D'), '');
    if (clean.length >= 6) {
      for (int i = 0; i < 6; i++) {
        _codeControllers[i].text = clean[i];
      }
      _focusNodes[5].unfocus();
      setState(() {});
      _submitConnect();
    }
  }

  void _onDigitChanged(int index, String value) {
    if (value.isNotEmpty) {
      if (value.length > 1) {
        final cleanDigits = value.replaceAll(RegExp(r'\D'), '');
        for (int i = 0; i < cleanDigits.length && (index + i) < 6; i++) {
          _codeControllers[index + i].text = cleanDigits[i];
        }
        final nextIndex = (index + cleanDigits.length).clamp(0, 5);
        _focusNodes[nextIndex].requestFocus();
        setState(() {});
        return;
      }

      if (index < 5) {
        _focusNodes[index + 1].requestFocus();
      } else {
        _focusNodes[index].unfocus();
      }
    }
    setState(() {});
  }

  void _onKeyDown(int index, RawKeyEvent event) {
    if (event is RawKeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.backspace) {
      if (_codeControllers[index].text.isEmpty && index > 0) {
        _focusNodes[index - 1].requestFocus();
        _codeControllers[index - 1].clear();
      }
    }
  }

  // --- Dynamic QR Code Dialog ---
  void _showFullScreenQrDialog() {
    final colors = context.colors;

    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.25),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "My QR Code",
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: Icon(
                      Icons.close_rounded,
                      color: colors.textSecondary,
                    ),
                    splashRadius: 20,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  "Have your contact scan this to connect instantly",
                  style: TextStyle(color: colors.textSecondary, fontSize: 12.5),
                ),
              ),
              const SizedBox(height: 24),

              // Generated QR Code
              Container(
                width: 260,
                height: 260,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.06),
                      blurRadius: 18,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: QrImageView(
                    data: _rawShareCode.isNotEmpty ? _rawShareCode : "000000",
                    version: QrVersions.auto,
                    size: 220.0,
                    gapless: false,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Colors.black,
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 24),

              TactileWrapper(
                enableHaptics: true,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: _myShareCode));
                  context.showSnackBar(
                    "Share code copied to clipboard",
                    type: SnackBarType.info,
                    duration: const Duration(seconds: 2),
                  );
                },
                builder: (context, isActive) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isActive
                        ? colors.cardLight.withValues(alpha: 0.7)
                        : colors.cardLight,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _myShareCode,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.copy_rounded,
                        size: 16,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImageFromGallery() async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );

      if (image == null) return; // User canceled

      // Use MobileScannerController to analyze the static image file
      final BarcodeCapture? capture = await _scannerController.analyzeImage(
        image.path,
      );

      if (capture != null && capture.barcodes.isNotEmpty) {
        final String? rawValue = capture.barcodes.first.rawValue;
        if (rawValue != null && rawValue.isNotEmpty) {
          HapticFeedback.mediumImpact();
          _fillCodeFromScan(rawValue);
          return;
        }
      }

      // Fallback if no valid QR was detected in the picked photo
      // AFTER
      if (mounted) {
        context.showSnackBar(
          "No valid QR code found in the selected image.",
          type: SnackBarType.error,
          duration: const Duration(seconds: 2),
        );
      }
      // AFTER
    } catch (e) {
      if (mounted) {
        context.showSnackBar(
          "Failed to read image from gallery.",
          type: SnackBarType.error,
          duration: const Duration(seconds: 2),
        );
      }
    }
  }

  Widget _buildDigitBox(int index) {
    final colors = context.colors;

    return SizedBox(
      width: 44,
      height: 52,
      child: RawKeyboardListener(
        focusNode: FocusNode(),
        onKey: (event) => _onKeyDown(index, event),
        child: TextField(
          controller: _codeControllers[index],
          focusNode: _focusNodes[index],
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: colors.textPrimary,
          ),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(1),
          ],
          decoration: InputDecoration(
            counterText: "",
            contentPadding: EdgeInsets.zero,
            filled: true,
            fillColor: colors.cardLight,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.hero, width: 1.5),
            ),
          ),
          onChanged: (val) => _onDigitChanged(index, val),
        ),
      ),
    );
  }

  Widget _buildCornerDecoration(Alignment alignment) {
    final isTop =
        alignment == Alignment.topLeft || alignment == Alignment.topRight;
    final isLeft =
        alignment == Alignment.topLeft || alignment == Alignment.bottomLeft;

    return Align(
      alignment: alignment,
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          border: Border(
            top: isTop
                ? BorderSide(color: context.colors.hero, width: 3.5)
                : BorderSide.none,
            bottom: !isTop
                ? BorderSide(color: context.colors.hero, width: 3.5)
                : BorderSide.none,
            left: isLeft
                ? BorderSide(color: context.colors.hero, width: 3.5)
                : BorderSide.none,
            right: !isLeft
                ? BorderSide(color: context.colors.hero, width: 3.5)
                : BorderSide.none,
          ),
        ),
      ),
    );
  }

  Future<void> _showSettingsExplanationDialog(BuildContext context) async {
    final colors = context.colors;

    final shouldOpen = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          "Camera Access Required",
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          "To scan QR codes directly and add contacts instantly, please allow camera access in your device settings.",
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
        actionsPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              "Not Now",
              style: TextStyle(
                color: colors.textSecondary,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.hero,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              "Open Settings",
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );

    if (shouldOpen == true) {
      final opened = await openAppSettings();
      if (!opened && mounted) {
        context.showSnackBar(
          "Could not open system settings.",
          type: SnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bool canSubmit = _enteredCode.length == 6 && !_isConnecting;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: SizedBox(
                height: 40,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TactileWrapper(
                        onTap: () => Navigator.pop(context),
                        builder: (context, isActive) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isActive
                                ? colors.cardLight
                                : colors.cardLight.withValues(alpha: 0),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: SvgPicture.asset(
                            'assets/icons/components/back.svg',
                            width: 20,
                            height: 20,
                            colorFilter: ColorFilter.mode(
                              colors.textPrimary,
                              BlendMode.srcIn,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Text(
                      "Connect User",
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Scrollable Body
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 24,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Live Camera Scanner Box
                          Center(
                            child: Container(
                              width: 210,
                              height: 210,
                              decoration: BoxDecoration(
                                color: colors.card,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: colors.cardLight.withValues(
                                    alpha: 0.8,
                                  ),
                                  width: 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(23),
                                child: Stack(
                                  children: [
                                    // Camera Stream
                                    // Inside your viewfinder Stack:
                                    MobileScanner(
                                      controller: _scannerController,
                                      onDetect: (capture) {
                                        if (_isProcessingScan) return;
                                        final List<Barcode> barcodes =
                                            capture.barcodes;
                                        for (final barcode in barcodes) {
                                          final rawValue = barcode.rawValue;
                                          if (rawValue != null &&
                                              rawValue.isNotEmpty) {
                                            _isProcessingScan = true;
                                            HapticFeedback.mediumImpact();
                                            _fillCodeFromScan(rawValue);
                                            Future.delayed(
                                              const Duration(seconds: 2),
                                              () {
                                                if (mounted)
                                                  _isProcessingScan = false;
                                              },
                                            );
                                            break;
                                          }
                                        }
                                      },
                                      errorBuilder: (context, error) {
                                        debugPrint(
                                          '🚨 CAMERA ERROR: ${error.errorCode} | ${error.errorDetails?.message}',
                                        ); // 👈 ADD THIS

                                        final bool isPermissionDenied =
                                            error.errorCode ==
                                            MobileScannerErrorCode
                                                .permissionDenied;

                                        return Center(
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16.0,
                                              vertical: 8.0,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                SvgPicture.asset(
                                                  'assets/icons/components/scan_qr.svg',
                                                  width: 32,
                                                  height: 32,
                                                  colorFilter: ColorFilter.mode(
                                                    colors.textSecondary
                                                        .withOpacity(0.5),
                                                    BlendMode.srcIn,
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  isPermissionDenied
                                                      ? "Camera permission is denied"
                                                      : "Unable to start camera",
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: colors.textSecondary,
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                if (isPermissionDenied) ...[
                                                  const SizedBox(height: 10),
                                                  TactileWrapper(
                                                    enableHaptics: true,
                                                    onTap: () =>
                                                        _showSettingsExplanationDialog(
                                                          context,
                                                        ),
                                                    builder:
                                                        (
                                                          context,
                                                          isActive,
                                                        ) => AnimatedContainer(
                                                          duration:
                                                              const Duration(
                                                                milliseconds:
                                                                    150,
                                                              ),
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 12,
                                                                vertical: 6,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: isActive
                                                                ? colors
                                                                      .heroLight
                                                                : colors.hero,
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  8,
                                                                ),
                                                          ),
                                                          child: const Text(
                                                            "Open Settings",
                                                            style: TextStyle(
                                                              color:
                                                                  Colors.white,
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                          ),
                                                        ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),

                                    // Gallery Picker Button (Top-Left)
                                    Positioned(
                                      top: 10,
                                      left: 10,
                                      child: TactileWrapper(
                                        enableHaptics: true,
                                        onTap: _pickImageFromGallery,
                                        builder: (context, isActive) =>
                                            AnimatedContainer(
                                              duration: const Duration(
                                                milliseconds: 150,
                                              ),
                                              padding: const EdgeInsets.all(6),
                                              decoration: BoxDecoration(
                                                color: isActive
                                                    ? Colors.black.withValues(
                                                        alpha: 0.65,
                                                      )
                                                    : Colors.black.withValues(
                                                        alpha: 0.4,
                                                      ),
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.photo_library_rounded,
                                                color: Colors.white,
                                                size: 16,
                                              ),
                                            ),
                                      ),
                                    ),

                                    // Torch / Flash Button (Top-Right)
                                    Positioned(
                                      top: 10,
                                      right: 10,
                                      child: ValueListenableBuilder<MobileScannerState>(
                                        valueListenable: _scannerController,
                                        builder: (context, state, child) {
                                          final isTorchOn =
                                              state.torchState == TorchState.on;
                                          return TactileWrapper(
                                            enableHaptics: true,
                                            onTap: () => _scannerController
                                                .toggleTorch(),
                                            builder: (context, isActive) =>
                                                AnimatedContainer(
                                                  duration: const Duration(
                                                    milliseconds: 150,
                                                  ),
                                                  padding: const EdgeInsets.all(
                                                    6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: isTorchOn
                                                        ? (isActive
                                                              ? colors.heroLight
                                                              : colors.hero
                                                                    .withValues(
                                                                      alpha:
                                                                          0.85,
                                                                    ))
                                                        : (isActive
                                                              ? Colors.black
                                                                    .withValues(
                                                                      alpha:
                                                                          0.65,
                                                                    )
                                                              : Colors.black
                                                                    .withValues(
                                                                      alpha:
                                                                          0.4,
                                                                    )),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: Icon(
                                                    isTorchOn
                                                        ? Icons.flash_on_rounded
                                                        : Icons
                                                              .flash_off_rounded,
                                                    color: Colors.white,
                                                    size: 16,
                                                  ),
                                                ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 20),

                          // 2. OR Divider
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Divider(
                                    color: colors.cardLight.withValues(
                                      alpha: 0.6,
                                    ),
                                    thickness: 1,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    "OR",
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Divider(
                                    color: colors.cardLight.withValues(
                                      alpha: 0.6,
                                    ),
                                    thickness: 1,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 20),

                          // 3. Centralized Manual Code Entry
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                "ENTER 6-DIGIT CODE",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _buildDigitBox(0),
                                  const SizedBox(width: 6),
                                  _buildDigitBox(1),
                                  const SizedBox(width: 6),
                                  _buildDigitBox(2),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    child: Text(
                                      "-",
                                      style: TextStyle(
                                        color: colors.textSecondary,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  _buildDigitBox(3),
                                  const SizedBox(width: 6),
                                  _buildDigitBox(4),
                                  const SizedBox(width: 6),
                                  _buildDigitBox(5),
                                ],
                              ),
                            ],
                          ),

                          const SizedBox(height: 24),

                          // 4. Share Code, Timer & QR Action
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                "YOUR SHARE CODE",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Row 1: Code + QR Action
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    _isFetchingCode ? "•••-•••" : _myShareCode,
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.4,
                                    ),
                                  ),
                                  const SizedBox(width: 6),

                                  // QR Button with circular background hover
                                  TactileWrapper(
                                    onTap: _showFullScreenQrDialog,
                                    builder: (context, isActive) =>
                                        AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 150,
                                          ),
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: isActive
                                                ? colors.cardLight
                                                : colors.cardLight.withValues(
                                                    alpha: 0,
                                                  ),
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                          ),
                                          child: SvgPicture.asset(
                                            'assets/icons/components/show_qr.svg',
                                            width: 18,
                                            height: 18,
                                            colorFilter: ColorFilter.mode(
                                              colors.textPrimary,
                                              BlendMode.srcIn,
                                            ),
                                          ),
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),

                              // Row 2: Expiry Countdown Text (no pill background)
                              Text(
                                "Expires in $_formattedTime",
                                style: TextStyle(
                                  color: colors.red,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Row 3: Generate Text Button (text color hover hero -> heroLight, static text)
                              TactileWrapper(
                                onTap: _isFetchingCode
                                    ? null
                                    : _generateNewCode,
                                builder: (context, isActive) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 150),
                                    style: TextStyle(
                                      color: _isFetchingCode
                                          ? colors.textSecondary.withValues(
                                              alpha: 0.5,
                                            )
                                          : (isActive
                                                ? colors.heroLight
                                                : colors.hero),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    child: const Text("Generate Again"),
                                  ),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 8),

                          /*// 5. Add Contact Button
                          MouseRegion(
                            cursor: canSubmit
                                ? SystemMouseCursors.click
                                : SystemMouseCursors.basic,
                            onEnter: (_) =>
                                setState(() => _isAddContactHovered = true),
                            onExit: (_) =>
                                setState(() => _isAddContactHovered = false),
                            child: AnimatedContainer(
                              height: 44,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                              decoration: BoxDecoration(
                                color: !canSubmit
                                    ? colors.hero.withOpacity(0.4)
                                    : (_isAddContactHovered
                                          ? colors.heroLight
                                          : colors.hero),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  elevation: 0,
                                  shadowColor: Colors.transparent,
                                  backgroundColor: Colors.transparent,
                                  surfaceTintColor: Colors.transparent,
                                  overlayColor: Colors.transparent,
                                  minimumSize: const Size(double.infinity, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: canSubmit ? _submitConnect : null,
                                child: _isConnecting
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text(
                                        "Add Contact",
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
                                      ),
                              ),
                            ),
                          
                          
                          ),
                        
*/
                          Padding(
                            padding: const EdgeInsets.only(top: 14, bottom: 14),
                            child: Center(
                              child: SizedBox(
                                width: 100,
                                height: 38,
                                child: TactileWrapper(
                                  enableHaptics: true,
                                  onTap: canSubmit ? _submitConnect : null,
                                  builder: (context, isActive) =>
                                      AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 150,
                                        ),
                                        curve: Curves.easeInOut,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: !canSubmit
                                              ? (Color.lerp(
                                                      colors.cardLight,
                                                      Colors.black,
                                                      0.15,
                                                    ) ??
                                                    colors.cardLight)
                                              : (isActive
                                                    ? colors.heroLight
                                                    : colors.hero),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: _isConnecting
                                            ? const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                              )
                                            : const Text(
                                                "Save",
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13,
                                                ),
                                              ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
