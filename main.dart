import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';
import 'notification_service.dart';

const String unityGameId = '800527052';
const String unityRewardedPlacement = 'BP_Rewarded_Android';
const String unityInterstitialPlacement = 'BP_Interstitial_Android';
const String unityBannerPlacement = 'BP_Banner_Android';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Start the game UI immediately. Notification setup must never prevent
  // the app from opening if Android notification services are unavailable.
  runApp(const BlockBlastApp());
  unawaited(_initializeOptionalAppServices());
}

Future<void> _initializeOptionalAppServices() async {
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  } catch (error) {
    debugPrint('Immersive UI setup failed: $error');
  }

  try {
    await NotificationService.initialize();
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.resumed) {
      await NotificationService.cancelDailyReminders();
    } else {
      await NotificationService.scheduleDailyReminders();
    }
  } catch (error) {
    debugPrint('Optional notification setup failed; game will continue: $error');
  }
}

class BlockBlastApp extends StatelessWidget {
  const BlockBlastApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(
        title: 'SUPER BLOCK BLAST',
        debugShowCheckedModeBanner: false,
        home: GameScreen(),
      );
}

class GameScreen extends StatefulWidget {
  const GameScreen({super.key});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with WidgetsBindingObserver {
  late WebViewController controller;
  String? loadError;
  bool _webViewReady = false;
  bool _loading = false;
  bool _unityBannerEnabled = false;
  bool _unityReady = false;
  String _unityBannerPlacement = unityBannerPlacement;
  String _unityGameId = unityGameId;
  bool _unityTestMode = true;
  String _unityBannerStatus = 'Unity banner: waiting for configuration';
  Future<void>? _unityInitFuture;
  Timer? _splashFallback;
  Timer? _unityBannerRetryTimer;
  Timer? _internetCheckTimer;
  Timer? _startupInterstitialTimer;
  Timer? _startupSplashTimeout;
  bool _startupSplashRequested = false;
  bool _adsConfigReceived = false;
  bool _startupSplashFlowStarted = false;
  int _unityBannerRetryAttempt = 0;
  bool _hasInternet = false;
  bool _unityBannerLoaded = false;
  bool _unityStartupInterstitialEnabled = false;
  bool _startupInterstitialAttempted = false;
  String _unityInterstitialPlacement = unityInterstitialPlacement;
  Key _unityBannerKey = UniqueKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _internetCheckTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      unawaited(_checkInternetAccess());
    });
    unawaited(_checkInternetAccess());
    _loadGame();
  }

  Future<void> _checkInternetAccess() async {
    // Some carriers/private DNS setups block Google's 204 endpoint even when
    // the device can reach ad networks. Probe independent endpoints in parallel
    // so startup video ads are not incorrectly disabled on a working connection.
    final probes = <Future<bool>>[
      http.get(
        Uri.parse('https://www.google.com/generate_204'),
        headers: const {'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 4)).then((r) => r.statusCode == 204).catchError((_) => false),
      http.get(
        Uri.parse('https://connectivitycheck.gstatic.com/generate_204'),
        headers: const {'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 4)).then((r) => r.statusCode == 204).catchError((_) => false),
      http.get(
        Uri.parse('https://www.cloudflare.com/cdn-cgi/trace'),
        headers: const {'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 4)).then((r) => r.statusCode == 200).catchError((_) => false),
    ];
    final results = await Future.wait(probes);
    final online = results.any((reachable) => reachable);
    if (!mounted || online == _hasInternet) return;
    setState(() {
      _hasInternet = online;
      _unityBannerLoaded = false;
      _unityBannerKey = UniqueKey();
      if (!online) {
        _unityBannerRetryTimer?.cancel();
        _unityBannerRetryTimer = null;
        _unityBannerRetryAttempt = 0;
      }
    });
    if (online && (_unityBannerEnabled || _unityStartupInterstitialEnabled)) {
      // Initialize Unity whenever either banner or startup interstitial is enabled.
      // Banner may be disabled while Unity video ads remain enabled.
      unawaited(_ensureUnityInitialized().then((_) {
        if (mounted && _hasInternet) {
          if (_unityBannerEnabled) setState(() => _unityBannerKey = UniqueKey());
        }
      }).catchError((error) {
        debugPrint('Unity Ads reinitialization after reconnect failed: $error');
      }));
      debugPrint('Internet restored; Unity Ads initialization/request restarted');
    } else if (!online) {
      debugPrint('Internet unavailable; hiding all banner space');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Suppress reminders while the game is open; restore daily alarms when
    // the app moves to background. These are local alarms, not server push.
    if (state == AppLifecycleState.resumed) {
      unawaited(NotificationService.cancelDailyReminders());
      if (_unityBannerEnabled && _unityReady && _unityBannerStatus.startsWith('BANNER FAILED')) {
        _scheduleUnityBannerRetry();
      }
    } else if (state == AppLifecycleState.paused) {
      unawaited(NotificationService.scheduleDailyReminders());
    }

    if (!_webViewReady) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      controller.runJavaScript(
        'if (window.saveBlockBlastProgress) { window.saveBlockBlastProgress(); }',
      ).catchError((error) {
        debugPrint('Block Blast background save failed: $error');
      });
    }
  }

  Future<void> _saveAndLaunchExternalUri(Uri uri) async {
    // Save the current board/tray before opening an advertiser outside the game.
    // If Android recreates the Activity, the saved match is restored directly.
    if (_webViewReady) {
      try {
        await controller.runJavaScript(
          'if (window.saveBlockBlastProgress) { window.saveBlockBlastProgress(); } '
          'try { localStorage.setItem("bb_resume_after_ad", "1"); } catch (e) {}',
        );
      } catch (error) {
        debugPrint('Pre-ad game save failed: $error');
      }
    }
    await _launchExternalUri(uri);
  }

  Future<void> _launchExternalUri(Uri uri) async {
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && uri.scheme.toLowerCase() == 'mailto' && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('No email app found'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (error) {
      debugPrint('External URL launch failed: $error');
      if (uri.scheme.toLowerCase() == 'mailto' && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('No email app found'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _handleUnityMessage(String raw) async {
    if (raw == 'showInterstitial') {
      await _showUnityVideoAd(unityInterstitialPlacement, rewarded: false);
      return;
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final type = data['type']?.toString();
      if (type == 'startupSplashReady') {
        _startupSplashRequested = true;
        _startupSplashTimeout?.cancel();
        // Wait for the remote ad configuration before deciding whether to
        // reveal Home. The previous 10-second timer could expire while the
        // Firestore config was still loading, skipping the startup ad entirely.
        _startupSplashTimeout = Timer(const Duration(seconds: 45), () {
          debugPrint('Startup splash safety timeout; opening home');
          unawaited(_finishStartupSplash());
        });
        if (_adsConfigReceived) {
          if (_unityStartupInterstitialEnabled) {
            if (_unityReady) unawaited(_runStartupSplashAdFlow());
          } else {
            unawaited(_finishStartupSplash());
          }
        }
      } else if (type == 'adsConfig') {
        if (!mounted) return;
        _adsConfigReceived = true;
        _unityBannerRetryTimer?.cancel();
        _unityBannerRetryTimer = null;
        _unityBannerRetryAttempt = 0;
        setState(() {
          _unityBannerKey = UniqueKey();
          _unityBannerEnabled = data['provider'] == 'unity' && data['bannerEnabled'] == true;
          _unityStartupInterstitialEnabled = data['unityVideoEnabled'] == true || (data['provider'] == 'unity' && data['interstitialEnabled'] == true);
          final interstitialPlacement = data['interstitialPlacement']?.toString().trim() ?? '';
          _unityInterstitialPlacement = interstitialPlacement.isNotEmpty ? interstitialPlacement : unityInterstitialPlacement;
          _unityBannerLoaded = false;
          _unityTestMode = data['testMode'] == true;
          final gameId = data['gameId']?.toString().trim() ?? '';
          _unityGameId = gameId.isNotEmpty ? gameId : unityGameId;
          final placement = data['bannerPlacement']?.toString().trim() ?? '';
          _unityBannerPlacement = placement.isNotEmpty ? placement : unityBannerPlacement;
        });
        if (data['provider'] == 'unity' || data['unityVideoEnabled'] == true) {
          if (mounted) setState(() => _unityBannerStatus = _unityBannerEnabled ? 'Unity Ads initializing...' : 'Unity banner disabled by remote config');
          try {
            await _ensureUnityInitialized();
            if (mounted) setState(() => _unityBannerStatus = 'Unity initialized; requesting banner...');
            if (_startupSplashRequested) {
              unawaited(_runStartupSplashAdFlow());
            }
          } catch (error) {
            if (mounted) setState(() => _unityBannerStatus = 'Unity init failed: $error');
            if (_startupSplashRequested) unawaited(_finishStartupSplash());
            rethrow;
          }
        } else if (_startupSplashRequested) {
          // Ads are disabled by remote config; Home can now safely open.
          unawaited(_finishStartupSplash());
        }
      } else if (type == 'showRewarded' || type == 'showInterstitial') {
        final rewarded = type == 'showRewarded';
        final requestId = data['requestId']?.toString() ?? '';
        final placement = data['placementId']?.toString().trim() ?? '';
        await _showUnityVideoAd(placement.isNotEmpty ? placement : (rewarded ? unityRewardedPlacement : unityInterstitialPlacement), rewarded: rewarded, requestId: requestId);
      }
    } catch (error) { debugPrint('Unity Ads bridge message failed: $error'); }
  }

  Future<void> _ensureUnityInitialized() async {
    if (await UnityAds.isInitialized()) {
      if (!_unityReady && mounted) setState(() => _unityReady = true);
      return;
    }
    if (_unityInitFuture == null) {
      final initialized = Completer<void>();
      _unityInitFuture = initialized.future;
      UnityAds.init(
        gameId: _unityGameId,
        testMode: _unityTestMode,
        onComplete: () {
          debugPrint('Unity Ads initialized (testMode: $_unityTestMode)');
          if (mounted) setState(() { _unityReady = true; _unityBannerStatus = 'Unity initialized; requesting banner...'; });
          if (!initialized.isCompleted) initialized.complete();
        },
        onFailed: (error, message) {
          debugPrint('Unity Ads init failed: $error $message');
          if (mounted) setState(() { _unityReady = false; _unityBannerStatus = 'Unity init failed: $error $message'; });
          if (!initialized.isCompleted) {
            initialized.completeError(StateError('$error: $message'));
          }
          _unityInitFuture = null;
        },
      ).catchError((error) {
        if (!initialized.isCompleted) initialized.completeError(error);
        _unityInitFuture = null;
      });
    }
    try {
      await _unityInitFuture!.timeout(const Duration(seconds: 30));
    } catch (error) {
      _unityInitFuture = null;
      rethrow;
    }
    if (!await UnityAds.isInitialized()) throw StateError('Unity Ads initialization failed');
    if (mounted && !_unityReady) setState(() => _unityReady = true);
  }

  void _scheduleUnityBannerRetry() {
    if (!mounted || !_unityBannerEnabled || !_unityReady || _unityBannerRetryTimer != null) return;
    final seconds = _unityBannerRetryAttempt == 0
        ? 30
        : (_unityBannerRetryAttempt == 1 ? 60 : 120);
    _unityBannerRetryAttempt++;
    _unityBannerRetryTimer = Timer(Duration(seconds: seconds), () {
      _unityBannerRetryTimer = null;
      if (!mounted || !_unityBannerEnabled || !_unityReady) return;
      setState(() {
        _unityBannerKey = UniqueKey();
        _unityBannerStatus = 'Unity banner retrying...';
      });
    });
  }

  Future<void> _runStartupSplashAdFlow() async {
    if (!mounted ||
        !_startupSplashRequested ||
        _startupSplashFlowStarted ||
        !_unityStartupInterstitialEnabled) {
      return;
    }
    _startupSplashFlowStarted = true;
    _startupInterstitialAttempted = true;
    try {
      await _ensureUnityInitialized().timeout(const Duration(seconds: 20));
      final loaded = Completer<bool>();
      await UnityAds.load(
        placementId: _unityInterstitialPlacement,
        onComplete: (id) {
          debugPrint('Startup splash interstitial preloaded: $id');
          if (!loaded.isCompleted) loaded.complete(true);
        },
        onFailed: (id, error, message) {
          debugPrint('Startup splash interstitial load failed ($id): $error $message');
          if (!loaded.isCompleted) loaded.complete(false);
        },
      );
      final hasAd = await loaded.future.timeout(
        const Duration(seconds: 7),
        onTimeout: () => false,
      );
      if (!hasAd || !mounted) return;

      // The short preload timeout has served its purpose. Let the full-screen
      // creative finish naturally; a separate close watchdog handles SDK stalls.
      _startupSplashTimeout?.cancel();
      _startupSplashTimeout = null;
      final closed = Completer<void>();
      await UnityAds.showVideoAd(
        placementId: _unityInterstitialPlacement,
        onComplete: (id) {
          debugPrint('Startup splash interstitial closed: $id');
          if (!closed.isCompleted) closed.complete();
        },
        onSkipped: (id) {
          debugPrint('Startup splash interstitial skipped: $id');
          if (!closed.isCompleted) closed.complete();
        },
        onFailed: (id, error, message) {
          debugPrint('Startup splash interstitial show failed ($id): $error $message');
          if (!closed.isCompleted) closed.complete();
        },
      );
      await closed.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () => debugPrint('Startup splash interstitial close timeout'),
      );
    } catch (error) {
      debugPrint('Startup splash ad flow failed; continuing to home: $error');
    } finally {
      await _finishStartupSplash();
    }
  }

  Future<void> _finishStartupSplash() async {
    _startupSplashTimeout?.cancel();
    _startupSplashTimeout = null;
    if (!_startupSplashRequested || !mounted) return;
    _startupSplashRequested = false;
    try {
      await controller.runJavaScript(
        'if (window.bbHideSplash) { window.bbHideSplash(); }',
      );
    } catch (error) {
      debugPrint('Could not dismiss startup splash through bridge: $error');
    }
  }

  Future<void> _maybeShowStartupInterstitial() async {
    if (!mounted ||
        !_webViewReady ||
        !_unityReady ||
        !_unityStartupInterstitialEnabled ||
        _startupInterstitialAttempted ||
        _startupInterstitialTimer != null) {
      return;
    }

    // Let the first game screen settle before showing the launch ad.
    // The Unity SDK's load result is the authoritative check for ad availability;
    // a separate connectivity URL can be blocked while Unity Ads itself works.
    _startupInterstitialTimer = Timer(const Duration(seconds: 3), () {
      _startupInterstitialTimer = null;
      if (!mounted ||
          !_webViewReady ||
          !_unityReady ||
          !_unityStartupInterstitialEnabled ||
          _startupInterstitialAttempted) {
        return;
      }
      // One attempt per cold app launch. If there is no connection/fill,
      // Unity load fails and the game continues without blocking.
      _startupInterstitialAttempted = true;
      debugPrint('Requesting delayed startup Unity interstitial');
      unawaited(_showUnityVideoAd(_unityInterstitialPlacement, rewarded: false));
    });
  }

  Future<void> _showUnityVideoAd(String placementId, {required bool rewarded, String requestId = ''}) async {
    try {
      await _ensureUnityInitialized();
      final loadResult = Completer<bool>();
      await UnityAds.load(
        placementId: placementId,
        onComplete: (id) { debugPrint('Unity ad loaded: $id'); if (!loadResult.isCompleted) loadResult.complete(true); },
        onFailed: (id, error, message) { debugPrint('Unity ad load failed ($id): $error $message'); if (!loadResult.isCompleted) loadResult.complete(false); },
      );
      if (!await loadResult.future.timeout(const Duration(seconds: 20), onTimeout: () => false)) {
        if (rewarded && requestId.isNotEmpty) _sendUnityAdResult(requestId, false);
        return;
      }
      await UnityAds.showVideoAd(
        placementId: placementId,
        onComplete: (id) { if (rewarded && requestId.isNotEmpty) _sendUnityAdResult(requestId, true); },
        onSkipped: (id) { if (rewarded && requestId.isNotEmpty) _sendUnityAdResult(requestId, false); },
        onFailed: (id, error, message) {
          debugPrint('Unity ad show failed ($id): $error $message');
          if (rewarded && requestId.isNotEmpty) _sendUnityAdResult(requestId, false);
        },
      );
    } catch (error) {
      debugPrint('Unity ad request failed: $error');
      if (rewarded && requestId.isNotEmpty) _sendUnityAdResult(requestId, false);
    }
  }

  Future<void> _sendUnityAdResult(String requestId, bool completed) async {
    if (!_webViewReady || requestId.isEmpty) return;
    try {
      final payload = jsonEncode({'requestId': requestId, 'completed': completed});
      await controller.runJavaScript('if (window.bbUnityAdResult) { window.bbUnityAdResult(' + payload + '); }');
    } catch (error) { debugPrint('Unity ad result bridge failed: $error'); }
  }
  Future<void> _handleBridgeMessage(String raw) async {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (decoded['type'] == 'share') {
        final text = decoded['text']?.toString() ?? '';
        if (text.isNotEmpty) await Share.share(text, subject: decoded['subject']?.toString());
        return;
      }
      final rawUrl = decoded['url']?.toString() ?? '';
      if (decoded['type'] != 'openUrl') return;
      final uri = Uri.tryParse(rawUrl);
      if (uri == null) return;
      final scheme = uri.scheme.toLowerCase();
      if (['http', 'https'].contains(scheme)) {
        if (uri.host.isEmpty) return;
        if (uri.host == 'play.google.com' &&
            uri.path == '/store/apps/details' &&
            (uri.queryParameters['id'] ?? '').isNotEmpty) {
          final marketUri = Uri(
            scheme: 'market',
            host: 'details',
            queryParameters: {'id': uri.queryParameters['id']!},
          );
          if (await launchUrl(marketUri, mode: LaunchMode.externalApplication)) return;
        }
      } else if (!['mailto', 'tel', 'sms', 'intent', 'market'].contains(scheme)) {
        return;
      }
      await _launchExternalUri(uri);
    } catch (error) {
      debugPrint('AppBridge action failed: $error');
    }
  }

  Future<void> _handleFirebaseFetchMessage(String raw) async {
    String requestId = '';
    Map<String, dynamic> result;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      requestId = decoded['requestId']?.toString() ?? '';
      final uri = Uri.tryParse(decoded['url']?.toString() ?? '');
      if (requestId.isEmpty || uri == null || uri.scheme != 'https') {
        throw const FormatException('Invalid Firebase request URL');
      }
      final host = uri.host.toLowerCase();
      final allowedHost = host == 'firestore.googleapis.com' ||
          host.endsWith('.firebasedatabase.app') ||
          host.endsWith('.firebaseio.com');
      if (!allowedHost) throw const FormatException('Firebase request host is not allowed');
      final response = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 8));
      result = {'requestId': requestId, 'status': response.statusCode, 'body': response.body};
    } catch (error) {
      result = {'requestId': requestId, 'status': 0, 'error': '${error.runtimeType}: $error'};
    }
    if (!mounted || requestId.isEmpty) return;
    try {
      await controller.runJavaScript(
        'if (window.bbNativeFetchResult) { window.bbNativeFetchResult(${jsonEncode(result)}); }',
      );
    } catch (error) {
      debugPrint('Firebase fetch bridge response failed: $error');
    }
  }
  Future<void> _sendAppInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final payload = jsonEncode({'version': info.version, 'packageName': info.packageName});
      await controller.runJavaScript('if (window.bbSetAppInfo) { window.bbSetAppInfo($payload); }');
    } catch (error) {
      debugPrint('Package info bridge unavailable: $error');
    }
  }

  Future<void> _hideHtmlSplash() async {
    try {
      await controller.runJavaScript(
        'if (window.bbHideSplash) { window.bbHideSplash(); }',
      );
    } catch (error) {
      debugPrint('Splash hide callback failed: $error');
    }
  }

  void _handleMainFrameError(WebResourceError error) {
    if (error.isForMainFrame == false || !mounted) return;
    _splashFallback?.cancel();
    setState(() {
      _webViewReady = false;
      _loading = false;
      loadError = error.description;
    });
  }

  @override
  void dispose() {
    _splashFallback?.cancel();
    _unityBannerRetryTimer?.cancel();
    _internetCheckTimer?.cancel();
    _startupInterstitialTimer?.cancel();
    _startupSplashTimeout?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_webViewReady) {
      controller.runJavaScript(
        'if (window.saveBlockBlastProgress) { window.saveBlockBlastProgress(); }',
      ).catchError((error) {
        debugPrint('Block Blast dispose save failed: $error');
      });
    }
    super.dispose();
  }

  Future<void> _loadGame() async {
    if (_loading) return;
    _loading = true;
    _webViewReady = false;
    _splashFallback?.cancel();
    if (mounted) {
      setState(() {
        loadError = null;
      });
    }

    controller = WebViewController();
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.addJavaScriptChannel(
        'PostScoreAdChannel',
        onMessageReceived: (JavaScriptMessage message) => _handleUnityMessage(message.message),
      );
      await controller.addJavaScriptChannel(
        'AppBridge',
        onMessageReceived: (JavaScriptMessage message) =>
            _handleBridgeMessage(message.message),
      );
      await controller.addJavaScriptChannel(
        'FirebaseFetchChannel',
        onMessageReceived: (JavaScriptMessage message) =>
            _handleFirebaseFetchMessage(message.message),
      );
      await controller.setBackgroundColor(const Color(0xFF323B78));
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final scheme = uri.scheme.toLowerCase();
            if (scheme == 'http' || scheme == 'https') {
              // Keep the game WebView alive: open top-level advertiser pages
              // in the external browser instead of replacing/reloading the game.
              if (request.isMainFrame) {
                unawaited(_saveAndLaunchExternalUri(uri));
                return NavigationDecision.prevent;
              }
              return NavigationDecision.navigate;
            }
            // loadFlutterAsset uses this local asset URL for the game's entry page.
            if (scheme == 'file' &&
                request.url.startsWith('file:///android_asset/flutter_assets/')) {
              return NavigationDecision.navigate;
            }
            if (['mailto', 'tel', 'sms', 'intent', 'market'].contains(scheme)) {
              unawaited(_launchExternalUri(uri));
            }
            // javascript:, data:, other file URLs and unknown schemes are blocked.
            return NavigationDecision.prevent;
          },
          onPageFinished: (String url) {
            if (!mounted) return;
            _splashFallback?.cancel();
            setState(() {
              _webViewReady = true;
              _loading = false;
              loadError = null;
            });
            // HTML keeps the branded splash visible until the native ad gate responds.
            _sendAppInfo();
          },
          onWebResourceError: _handleMainFrameError,
        ),
      );

      // Hard fallback: never wait for Firebase, Firestore, sound, or admin config.
      _splashFallback = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        if (_webViewReady) {
          // HTML has its own local hard timeout; this native fallback only sends metadata.
          _sendAppInfo();
        } else {
          // Hide the stuck WebView splash behind a native retry screen if the
          // local asset has not finished loading by the hard 3-second deadline.
          setState(() {
            _loading = false;
            loadError ??= 'Game page did not finish loading in 3 seconds.';
          });
        }
      });

      // pubspec.yaml declares assets/block-blast.html; build.yml copies the root
      // block-blast.html into that exact asset path before flutter build.
      await controller.loadFlutterAsset('assets/block-blast.html');
    } catch (error, stack) {
      debugPrint('Block Blast asset load failed: $error');
      debugPrintStack(stackTrace: stack);
      _splashFallback?.cancel();
      if (mounted) {
        setState(() {
          loadError = error.toString();
          _loading = false;
          _webViewReady = false;
        });
      }
    }
  }

  Future<bool> _handleBack() async {
    if (!_webViewReady) return false;
    try {
      // First close any game-owned modal/settings screen.
      final result = await controller.runJavaScriptReturningResult(
        'window.bbHandleAndroidBack ? window.bbHandleAndroidBack() : false',
      );
      final handledByGame =
          result == true || result.toString().toLowerCase() == 'true';
      if (handledByGame) return true;

      // Ad landing pages are currently allowed inside this WebView. If one
      // opened over the game, Android Back must return to the previous page.
      if (await controller.canGoBack()) {
        await controller.goBack();
        return true;
      }
      return false;
    } catch (error) {
      debugPrint('Android back handling failed: $error');
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _handleBack();
        },
        child: Scaffold(
          backgroundColor: const Color(0xFF323B78),
          body: SafeArea(
            top: false,
            bottom: false,
            child: loadError != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Game load nahi ho paya. Internet ki zaroorat nahi hai; retry karein.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _loading ? null : _loadGame,
                            child: const Text('RETRY'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    children: [
                      Expanded(child: WebViewWidget(controller: controller)),
                      if (_unityBannerEnabled && _hasInternet && _unityReady)
                        Visibility(
                          // Keep the SDK view alive while requesting, but reserve
                          // absolutely no layout space until an ad is actually loaded.
                          visible: _unityBannerLoaded,
                          maintainState: true,
                          child: SizedBox(
                            height: 50,
                            width: double.infinity,
                            child: UnityBannerAd(
                              key: _unityBannerKey,
                              placementId: _unityBannerPlacement,
                              onLoad: (id) {
                                debugPrint('Unity banner loaded: $id');
                                _unityBannerRetryTimer?.cancel();
                                _unityBannerRetryTimer = null;
                                _unityBannerRetryAttempt = 0;
                                if (mounted && _hasInternet) {
                                  setState(() {
                                    _unityBannerLoaded = true;
                                    _unityBannerStatus = 'BANNER LOADED: $id';
                                  });
                                }
                              },
                              onFailed: (id, error, message) {
                                final details = 'BANNER FAILED | placement=$id | error=$error | message=$message';
                                debugPrint(details);
                                if (mounted) {
                                  setState(() {
                                    _unityBannerLoaded = false;
                                    _unityBannerStatus = details;
                                  });
                                  _scheduleUnityBannerRetry();
                                }
                              },
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      );
}
