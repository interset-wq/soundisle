import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/sonic_backdrop.dart';

/// Shared preference key remembering that the first-run tour was completed or
/// skipped.
const String onboardingSeenPref = 'ui.onboarding_seen_v1';

/// Shows [child] after the first-run tour, or immediately when the tour was
/// already seen.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate({super.key, required this.child});

  final Widget child;

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  bool? _seen;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var seen = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen = prefs.getBool(onboardingSeenPref) ?? false;
    } catch (_) {
      // Never trap the app behind a preference store failure.
    }
    if (!mounted) return;
    setState(() => _seen = seen);
  }

  Future<void> _finish() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(onboardingSeenPref, true);
    } catch (_) {
      // The tour was dismissed; let the app open even if persistence failed.
    }
    if (!mounted) return;
    setState(() => _seen = true);
  }

  @override
  Widget build(BuildContext context) {
    final seen = _seen;
    if (seen == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: const Center(child: BrandMark(size: 56)),
      );
    }
    if (!seen) return OnboardingPage(onDone: _finish);
    return widget.child;
  }
}

class _OnboardingSlideData {
  const _OnboardingSlideData({
    required this.eyebrow,
    required this.title,
    required this.body,
    required this.icon,
    required this.badges,
    required this.chips,
  });

  final String eyebrow;
  final String title;
  final String body;
  final IconData icon;
  final List<IconData> badges;
  final List<String> chips;
}

const _slides = <_OnboardingSlideData>[
  _OnboardingSlideData(
    eyebrow: '本地优先',
    title: '音乐留在自己的设备里',
    body:
        '声屿以本地曲库为核心：收藏、歌单、播放记录和设置都保存在本机；'
        '在线音源只负责搜索与获取歌曲，随时可以离线播放。',
    icon: Icons.library_music_rounded,
    badges: [Icons.lock_rounded, Icons.offline_pin_rounded],
    chips: ['本地曲库', '数据在本机', '离线播放'],
  ),
  _OnboardingSlideData(
    eyebrow: '聚合播放',
    title: '一次搜索，多源可用',
    body:
        '跨音源搜索歌曲、歌单与专辑，按音质与格式选择下载；'
        '支持自动回退、每日推荐、听歌统计和 TF 卡导出。',
    icon: Icons.travel_explore_rounded,
    badges: [Icons.graphic_eq_rounded, Icons.tune_rounded],
    chips: ['多音源聚合', '音质 / 格式', 'TF 卡导出'],
  ),
  _OnboardingSlideData(
    eyebrow: '随手可用',
    title: '手机与桌面，全都能用',
    body:
        '手机可从系统文件选择器导入本地音频、分享歌曲与歌单；'
        '桌面与 Agent 还能通过 CLI、MCP 和本地 HTTP API 控制声屿。',
    icon: Icons.devices_rounded,
    badges: [Icons.upload_file_rounded, Icons.share_rounded],
    chips: ['设备导入', '系统分享', 'CLI / MCP / API'],
  ),
];

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final PageController _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    if (_index >= _slides.length - 1) {
      widget.onDone();
      return;
    }
    await _controller.nextPage(
      duration: AppMotion.resolve(context, AppMotion.normal),
      curve: AppMotion.curve,
    );
  }

  Future<void> _previous() async {
    if (_index <= 0) return;
    await _controller.previousPage(
      duration: AppMotion.resolve(context, AppMotion.normal),
      curve: AppMotion.curve,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final last = _index == _slides.length - 1;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          SonicShoreBackground(accent: AppColors.accent, dark: dark),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const BrandMark(size: 34),
                          const SizedBox(width: 10),
                          const Text(
                            '声屿',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: widget.onDone,
                            child: const Text('跳过'),
                          ),
                        ],
                      ),
                      Expanded(
                        child: PageView.builder(
                          controller: _controller,
                          itemCount: _slides.length,
                          onPageChanged: (value) =>
                              setState(() => _index = value),
                          itemBuilder: (context, index) =>
                              _Slide(data: _slides[index]),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < _slides.length; i++)
                            AnimatedContainer(
                              duration: AppMotion.resolve(
                                context,
                                AppMotion.normal,
                              ),
                              curve: AppMotion.curve,
                              width: i == _index ? 22 : 8,
                              height: 8,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              decoration: BoxDecoration(
                                color: i == _index
                                    ? AppColors.accent
                                    : Theme.of(context).colorScheme.onSurface
                                          .withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          if (_index > 0) ...[
                            TextButton(
                              onPressed: _previous,
                              child: const Text('上一步'),
                            ),
                            const SizedBox(width: 8),
                          ] else
                            const SizedBox(width: 64),
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: FilledButton.icon(
                                onPressed: _next,
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.accent,
                                  foregroundColor: AppColors.onAccent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.md,
                                    ),
                                  ),
                                ),
                                icon: Icon(
                                  last
                                      ? Icons.check_rounded
                                      : Icons.arrow_forward_rounded,
                                ),
                                label: Text(last ? '开始使用' : '下一步'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Slide extends StatelessWidget {
  const _Slide({required this.data});

  final _OnboardingSlideData data;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        final visualHeight = wide
            ? (constraints.maxHeight * 0.82).clamp(220.0, 360.0)
            : (constraints.maxHeight * 0.46).clamp(160.0, 280.0);
        final visual = _SlideVisual(data: data, height: visualHeight);
        final copy = _SlideCopy(data: data, leftAligned: wide);
        if (wide) {
          return Center(
            child: Row(
              children: [
                Expanded(flex: 5, child: visual),
                const SizedBox(width: 36),
                Expanded(flex: 4, child: copy),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(children: [visual, const SizedBox(height: 24), copy]),
        );
      },
    );
  }
}

class _SlideVisual extends StatelessWidget {
  const _SlideVisual({required this.data, required this.height});

  final _OnboardingSlideData data;
  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final diameter = (height * 0.72).clamp(120.0, 240.0);
    final core = diameter * 0.48;
    final ring = Colors.white.withValues(alpha: dark ? 0.12 : 0.5);
    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.accent.withValues(alpha: dark ? 0.28 : 0.16),
            AppColors.accentAlt.withValues(alpha: dark ? 0.16 : 0.10),
          ],
        ),
        border: Border.all(color: ring.withValues(alpha: 0.45)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: diameter,
            height: diameter,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: ring, width: 1.2),
            ),
          ),
          Container(
            width: diameter * 0.72,
            height: diameter * 0.72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: ring.withValues(alpha: 0.7), width: 1),
            ),
          ),
          Container(
            width: core,
            height: core,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.accent, AppColors.accentAlt],
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.4),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Icon(
              data.icon,
              size: core * 0.44,
              color: AppColors.onAccent,
            ),
          ),
          if (data.badges.isNotEmpty)
            Positioned(
              top: 18,
              right: 18,
              child: _GlowingBadge(icon: data.badges[0]),
            ),
          if (data.badges.length > 1)
            Positioned(
              bottom: 18,
              left: 18,
              child: _GlowingBadge(icon: data.badges[1]),
            ),
        ],
      ),
    );
  }
}

class _GlowingBadge extends StatelessWidget {
  const _GlowingBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Icon(icon, size: 20, color: AppColors.accent),
    );
  }
}

class _SlideCopy extends StatelessWidget {
  const _SlideCopy({required this.data, required this.leftAligned});

  final _OnboardingSlideData data;
  final bool leftAligned;

  @override
  Widget build(BuildContext context) {
    final align = leftAligned
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    return Column(
      crossAxisAlignment: align,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Text(
            data.eyebrow,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppColors.accent,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          data.title,
          textAlign: leftAligned ? TextAlign.left : TextAlign.center,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          data.body,
          textAlign: leftAligned ? TextAlign.left : TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.7,
            color: context.neutral(0.58),
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: leftAligned ? WrapAlignment.start : WrapAlignment.center,
          children: [
            for (final chip in data.chips)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface
                      .withValues(alpha: 0.58),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(color: context.subtleBorder),
                ),
                child: Text(
                  chip,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
