// 앱마다 다른 건 OtherAppsStrings(문구)와 bodyBuilder(본문 감싸기)뿐. 색은 Theme에서만 가져온다.
// Android 바로 열기는 매니페스트 <queries>에 형제 패키지, iOS는 LSApplicationQueriesSchemes에 scheme이 있어야 한다.
import 'dart:convert';
import 'dart:io';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import 'developer_apps.dart';

const developerAppsUrl = 'https://apps.joon.is-a.dev/developer-apps.json';

class OtherAppsStrings {
  final String title;
  final String open;
  final String install;
  final String web;
  final String soundOn;
  final String soundOff;
  final String loadFailed;
  final String retry;
  final String empty;

  const OtherAppsStrings({
    required this.title,
    required this.open,
    required this.install,
    required this.web,
    required this.soundOn,
    required this.soundOff,
    required this.loadFailed,
    required this.retry,
    required this.empty,
  });
}

class OtherAppsScreen extends StatefulWidget {
  const OtherAppsScreen({super.key, required this.strings, this.bodyBuilder});

  final OtherAppsStrings strings;

  /// 본문을 감싼다 — 예: 태블릿에서 폭을 제한하는 앱 공용 위젯.
  final Widget Function(Widget body)? bodyBuilder;

  @override
  State<OtherAppsScreen> createState() => _OtherAppsScreenState();
}

class _OtherAppsScreenState extends State<OtherAppsScreen> {
  Future<List<DeveloperApp>>? _future;
  final _installed = <String, bool>{};
  String? _playingId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load(Localizations.localeOf(context).languageCode);
  }

  Future<List<DeveloperApp>> _load(String lang) async {
    final res = await http
        .get(Uri.parse(developerAppsUrl))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw HttpException('${res.statusCode}');
    final self = (await PackageInfo.fromPlatform()).packageName;
    final apps = parseDeveloperApps(
      utf8.decode(res.bodyBytes),
      isAndroid: Platform.isAndroid,
      selfId: self,
      lang: lang,
    );
    final installed = await Future.wait(apps.map(_canOpen));
    for (var i = 0; i < apps.length; i++) {
      _installed[apps[i].id] = installed[i];
    }
    return apps;
  }

  void _retry() => setState(
    () => _future = _load(Localizations.localeOf(context).languageCode),
  );

  // Android는 앱의 MainActivity를 컴포넌트로 직접 지정해 설치 여부를 본다.
  // `android-app://<pkg>`는 구글 앱(AppIndexingActivity)이 아무 패키지나 받아서 미설치 앱도
  // "열기"로 보였고, 패키지+LAUNCHER 카테고리는 플러그인이 MATCH_DEFAULT_ONLY로 확인해 항상 false다.
  // ponytail: 7개 앱 모두 `<패키지>.MainActivity`(Flutter 기본) — 다른 앱을 넣을 땐 JSON에 activity 필드 추가.
  AndroidIntent? _launcherIntent(DeveloperApp app) => app.androidPackage == null
      ? null
      : AndroidIntent(
          action: 'android.intent.action.MAIN',
          package: app.androidPackage,
          componentName: '${app.androidPackage}.MainActivity',
          flags: [Flag.FLAG_ACTIVITY_NEW_TASK],
        );

  Uri? _schemeUri(DeveloperApp app) =>
      app.iosUrlScheme == null ? null : Uri.parse('${app.iosUrlScheme}://');

  Future<bool> _canOpen(DeveloperApp app) async {
    try {
      if (Platform.isAndroid) {
        return await _launcherIntent(app)?.canResolveActivity() ?? false;
      }
      final uri = _schemeUri(app);
      return uri != null && await canLaunchUrl(uri);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _open(DeveloperApp app) async {
    if (!Platform.isAndroid) return _tryLaunch(_schemeUri(app)!);
    try {
      await _launcherIntent(app)!.launch();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tryLaunch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  Future<void> _openOrInstall(DeveloperApp app) async {
    if (_installed[app.id] == true && await _open(app)) return;
    if (Platform.isAndroid &&
        app.androidPackage != null &&
        await _tryLaunch(
          Uri.parse('market://details?id=${app.androidPackage}'),
        )) {
      return;
    }
    await _tryLaunch(Uri.parse(app.storeUrl));
  }

  Widget _wrap(Widget body) => widget.bodyBuilder?.call(body) ?? body;

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.title, style: Theme.of(context).textTheme.titleSmall),
      ),
      body: _wrap(
        FutureBuilder<List<DeveloperApp>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator.adaptive());
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.loadFailed,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _retry, child: Text(s.retry)),
                  ],
                ),
              );
            }
            final apps = snapshot.data!;
            if (apps.isEmpty) {
              return Center(
                child: Text(
                  s.empty,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              );
            }
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: apps.length,
              separatorBuilder: (_, _) => const SizedBox(height: 28),
              itemBuilder: (context, i) {
                final app = apps[i];
                return _AppCard(
                  app: app,
                  strings: s,
                  installed: _installed[app.id] == true,
                  playing: _playingId == app.id,
                  onTogglePlay: () => setState(
                    () => _playingId = _playingId == app.id ? null : app.id,
                  ),
                  onStopped: () {
                    if (mounted && _playingId == app.id) {
                      setState(() => _playingId = null);
                    }
                  },
                  onPrimary: () => _openOrInstall(app),
                  onWeb: () => _tryLaunch(Uri.parse(app.webUrl)),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _AppCard extends StatelessWidget {
  const _AppCard({
    required this.app,
    required this.strings,
    required this.installed,
    required this.playing,
    required this.onTogglePlay,
    required this.onStopped,
    required this.onPrimary,
    required this.onWeb,
  });

  final DeveloperApp app;
  final OtherAppsStrings strings;
  final bool installed;
  final bool playing;
  final VoidCallback onTogglePlay;
  final VoidCallback onStopped;
  final VoidCallback onPrimary;
  final VoidCallback onWeb;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (app.reel != null) ...[
          _ReelView(
            reel: app.reel!,
            playing: playing,
            strings: strings,
            onToggle: onTogglePlay,
            onStopped: onStopped,
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: CachedNetworkImage(
                imageUrl: app.icon,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                // 실패를 FlutterError(= Crashlytics fatal)로 올리지 않는다
                errorListener: (_) {},
                errorWidget: (_, _, _) => const SizedBox(
                  width: 40,
                  height: 40,
                  child: Icon(Icons.apps_rounded),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(app.name, style: text.titleSmall),
                  const SizedBox(height: 2),
                  Text(app.tagline, style: text.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: onPrimary,
                child: Text(installed ? strings.open : strings.install),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(onPressed: onWeb, child: Text(strings.web)),
          ],
        ),
      ],
    );
  }
}

/// 포스터 → 탭하면 그 자리에서 재생(음소거·반복). 다시 탭하면 멈추고 포스터로.
/// [playing]이 false가 되면 컨트롤러를 버린다 — 한 번에 하나만 재생(부모가 _playingId로 관리).
class _ReelView extends StatefulWidget {
  const _ReelView({
    required this.reel,
    required this.playing,
    required this.strings,
    required this.onToggle,
    required this.onStopped,
  });

  final DeveloperAppReel reel;
  final bool playing;
  final OtherAppsStrings strings;
  final VoidCallback onToggle;
  final VoidCallback onStopped;

  @override
  State<_ReelView> createState() => _ReelViewState();
}

class _ReelViewState extends State<_ReelView> {
  VideoPlayerController? _controller;
  bool _muted = true;

  @override
  void initState() {
    super.initState();
    if (widget.playing) _start();
  }

  @override
  void didUpdateWidget(covariant _ReelView old) {
    super.didUpdateWidget(old);
    if (widget.playing && !old.playing) _start();
    if (!widget.playing && old.playing) _stop();
  }

  Future<void> _start() async {
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.reel.mp4));
    _controller = c;
    _muted = true;
    try {
      await c.initialize();
      if (!mounted || _controller != c) {
        await c.dispose();
        return;
      }
      await c.setLooping(true);
      await c.setVolume(0);
      await c.play();
      if (mounted && _controller == c) setState(() {});
    } catch (_) {
      if (_controller == c) {
        _controller = null;
        widget.onStopped();
      }
      await c.dispose();
    }
  }

  void _stop() {
    final c = _controller;
    _controller = null;
    c?.dispose();
    if (mounted) setState(() {});
  }

  void _toggleSound() {
    final c = _controller;
    if (c == null) return;
    setState(() => _muted = !_muted);
    c.setVolume(_muted ? 0 : 1);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final ready = c != null && c.value.isInitialized;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: GestureDetector(
          onTap: widget.onToggle,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (ready)
                VideoPlayer(c)
              else
                CachedNetworkImage(
                  imageUrl: widget.reel.poster,
                  fit: BoxFit.cover,
                  errorListener: (_) {},
                  errorWidget: (_, _, _) => const SizedBox.shrink(),
                ),
              if (!widget.playing)
                const Center(
                  child: Icon(
                    Icons.play_circle_fill_rounded,
                    size: 64,
                    color: Colors.white70,
                  ),
                ),
              if (widget.playing && !ready)
                const Center(child: CircularProgressIndicator.adaptive()),
              if (ready)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: IconButton.filledTonal(
                    tooltip: _muted
                        ? widget.strings.soundOn
                        : widget.strings.soundOff,
                    onPressed: _toggleSound,
                    icon: Icon(
                      _muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
