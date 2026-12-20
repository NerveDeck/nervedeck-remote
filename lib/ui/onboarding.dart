/// The first run: what this is, how to connect, what it asks for. Swipe or Continue; Skip
/// goes straight to the computers.
library;

import 'package:material_ui/material_ui.dart';

import 'back.dart';
import 'common.dart';
import 'icons.dart';
import 'loader.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onPair, required this.onDemo, required this.onSkip});
  final VoidCallback onPair, onDemo, onSkip;

  @override
  State<OnboardingScreen> createState() => _OnboardingState();
}

class _OnboardingState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  static const _count = 3;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int to) => _pages.animateToPage(to, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);

  @override
  Widget build(BuildContext context) {
    final t = ThemeScope.of(context);
    final last = _page == _count - 1;

    Widget page(String title, String body, {Widget? top, List<Widget> rows = const []}) => Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(children: [
            if (top != null) ...[top, const SizedBox(height: 28)],
            Text(title, textAlign: TextAlign.center, style: textStyle(t.text, size: 26, weight: FontWeight.w700)),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(body, textAlign: TextAlign.center, style: textStyle(t.subtext)),
            ],
            if (rows.isNotEmpty) ...[const SizedBox(height: 24), Panel(children: rows)],
          ]),
        ),
      ),
    );

    Widget row(Widget lead, String title, [String? detail]) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(children: [
        lead,
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: textStyle(t.text, weight: FontWeight.w500)),
            if (detail != null) Text(detail, style: textStyle(t.subtext, size: 13)),
          ]),
        ),
      ]),
    );

    Widget number(int n) => Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.chip, shape: BoxShape.circle),
      child: Text('$n', style: textStyle(t.text, size: 13, weight: FontWeight.w700)),
    );

    return BackHandler(
      onBack: () {
        if (_page == 0) return false;
        _go(_page - 1);
        return true;
      },
      child: ColoredBox(
        color: t.bg,
        child: SafeArea(
          child: Column(children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: widget.onSkip, child: Text('Skip', style: textStyle(t.subtext))),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  page(
                    'Your deck, in your hand',
                    'The buttons you set up on your computer, a tap away on this screen.',
                    top: const KnobLoader(size: 140),
                  ),
                  page('Connect in a minute', 'NerveDeck needs its free app on your computer. This phone pairs with it once, then reconnects by itself.', rows: [
                    row(number(1), 'Install NerveDeck on your computer and open it'),
                    row(number(2), 'Join the same Wi-Fi as this phone'),
                    row(number(3), 'Scan the code under Devices, or tap your computer in the list'),
                  ]),
                  page('Private by design', 'NerveDeck asks for very little, and only when it needs it.', rows: [
                    row(Ico('camera', color: t.accent), 'Camera', 'Only to read the pairing code. Nothing is recorded or saved.'),
                    row(Ico('wifi', color: t.accent), 'Local network', 'To find and talk to your computer over your own Wi-Fi.'),
                    row(Ico('lock', color: t.accent), 'Encrypted, no account', 'Connections to your computer are encrypted and stay on your Wi-Fi.'),
                  ]),
                ],
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < _count; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: i == _page ? 18 : 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(color: i == _page ? t.accent : t.line, borderRadius: BorderRadius.circular(3)),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Pill(last ? 'Pair with QR code' : 'Continue', last ? widget.onPair : () => _go(_page + 1)),
                  SizedBox(
                    height: 44,
                    child: last
                        ? TextButton(onPressed: widget.onDemo, child: Text('No computer yet? Try the demo', style: textStyle(t.subtext)))
                        : null,
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
