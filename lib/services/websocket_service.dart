
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';

import '../utils/app_logger.dart';

class WebSocketService {
  WebSocketService._();

  static final WebSocketService instance = WebSocketService._();

  static const String _wsUrl =
      'wss://62.83.122.200.sslip.io/ws';

  // Ledger events stream
  final StreamController<Map<String, dynamic>>
      _ledgerEventsController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<Map<String, dynamic>> get ledgerEvents =>
      _ledgerEventsController.stream;

  bool get isConnected =>
      _socket != null && _socket!.readyState == WebSocket.open;

  WebSocket? _socket;

  Timer? _pingTimer;
  Timer? _reconnectTimer;

  bool _manuallyDisconnected = false;
  bool _isConnecting = false;

  int _reconnectAttempt = 0;

  // CONNECT
  Future<void> connect() async {
    _manuallyDisconnected = false;

    if (_isConnecting || _socket != null) return;

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) return;

    _isConnecting = true;
    _reconnectTimer?.cancel();

    try {
      final idToken = await user.getIdToken(_reconnectAttempt > 0);

      if (idToken == null ||
          idToken.isEmpty ||
          _manuallyDisconnected) {
        return;
      }

      final socket = await WebSocket.connect(_wsUrl);

      if (_manuallyDisconnected) {
        await socket.close();
        return;
      }

      _socket = socket;
      _reconnectAttempt = 0;
      //appLog('🔌 [WS] Connected to $_wsUrl');

      // Send Firebase authentication token
      socket.add(jsonEncode({
        'type': 'auth',
        'idToken': idToken,
      }));

      _startPingLoop();

      socket.listen(
        (dynamic rawData) {
          _handleMessage(rawData);
        },
        onError: (error) {
          appLog('❌ [WS] Socket error: $error');
          _cleanupSocket();
          _scheduleReconnect();
        },
        onDone: () {
          appLog('🔌 [WS] Socket closed (onDone)');
          _cleanupSocket();
          _scheduleReconnect();
        },
        cancelOnError: false,
      );
    } catch (error) {
      appLog('⚠️ [WS] Connect failed: $error');
      _cleanupSocket();
      _scheduleReconnect();
    } finally {
      _isConnecting = false;
    }
  }

  // HANDLE INCOMING MESSAGES
  void _handleMessage(dynamic rawData) {
    if (rawData is! String) return;

    try {
      final decoded = jsonDecode(rawData);

      if (decoded is! Map<String, dynamic>) return;

      final type = decoded['type'];

      if (type == 'auth_error') {
        disconnect();
        return;
      }

      if (type == 'ledger_event') {
        _ledgerEventsController.add(decoded);
      }
    } catch (error) {
      // Ignore malformed messages
    }
  }

  // PING LOOP
  void _startPingLoop() {
    _pingTimer?.cancel();

    _pingTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        final ws = _socket;

        if (ws != null && ws.readyState == WebSocket.open) {
          try {
            ws.add(jsonEncode({
              'type': 'ping',
            }));
          } catch (error) {
            // Ignore ping errors
          }
        }
      },
    );
  }

  // AUTOMATIC RECONNECTION
  void _scheduleReconnect() {
    if (_manuallyDisconnected) return;

    if (FirebaseAuth.instance.currentUser == null) return;

    if (_reconnectTimer?.isActive ?? false) return;

    final delaySeconds = min(
      30,
      pow(2, min(_reconnectAttempt, 5)).toInt(),
    );

    _reconnectAttempt++;
    appLog('🔄 [WS] Scheduling reconnect in ${delaySeconds}s (attempt $_reconnectAttempt)');

    _reconnectTimer = Timer(
      Duration(seconds: delaySeconds),
      () {
        connect();
      },
    );
  }

  // CLEANUP SOCKET
  void _cleanupSocket() {
    _pingTimer?.cancel();
    _pingTimer = null;

    try {
      _socket?.close();
    } catch (error) {
      // Ignore socket cleanup errors
    }

    _socket = null;
  }

  /// Call on app resume / wake so a suspended or closed socket reconnects immediately.
  Future<void> ensureConnected() async {
    if (_manuallyDisconnected) return;
    if (FirebaseAuth.instance.currentUser == null) return;

    final currentSocket = _socket;
    final isHealthy =
        currentSocket != null && currentSocket.readyState == WebSocket.open;

    //appLog('🩺 [WS] ensureConnected check -> isHealthy: $isHealthy, state: ${currentSocket?.readyState}');

    if (!isHealthy && !_isConnecting) {
      _cleanupSocket();
      await connect();
    }
  }

  // DISCONNECT
  Future<void> disconnect() async {
    _manuallyDisconnected = true;

    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    _cleanupSocket();
  }
}
