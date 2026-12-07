import 'package:flutter/material.dart';

import 'login_screen.dart';
import 'register_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/bagsakani_logo.dart';
import '../../widgets/dark_mode_toggle.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Which form the authentication page shows.
enum AuthMode { createAccount, signIn }

/// Log in and Create account on one page: a BagsakAni panel beside (wide
/// screens) or above (phones, small tablets) a card that holds both forms.
///
/// Switching is done in place with the tabs at the top of the card. Both
/// forms stay alive once opened, so what was typed in one is still there
/// after a look at the other. The forms themselves ([LoginForm],
/// [RegisterForm]) own all validation and the calls to the backend.
class AuthPage extends StatefulWidget {
  const AuthPage({super.key, required this.initialMode, this.initialEmail});

  final AuthMode initialMode;

  /// Prefills the log-in email.
  final String? initialEmail;

  /// From this width the two panels sit side by side.
  static const double splitMinWidth = 900;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> with SingleTickerProviderStateMixin {
  static const Duration _switchDuration = Duration(milliseconds: 400);

  late AuthMode _mode = widget.initialMode;

  /// Forms are built the first time they are shown, then kept.
  late final Set<AuthMode> _opened = {widget.initialMode};

  /// Replayed on every switch: the incoming form and the panel copy fade and
  /// slide in together.
  late final AnimationController _switch =
      AnimationController(vsync: this, duration: _switchDuration, value: 1);

  @override
  void dispose() {
    _switch.dispose();
    super.dispose();
  }

  void _show(AuthMode mode) {
    if (mode == _mode) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _mode = mode;
      _opened.add(mode);
    });
    if (AppMotion.reduced(context)) {
      _switch.value = 1;
    } else {
      _switch.forward(from: 0);
    }
  }

  /// Log in is the right-hand tab, so it comes in from the right.
  double get _direction => _mode == AuthMode.signIn ? 1 : -1;

  Widget _switchIn(Widget child) =>
      _SwitchIn(animation: _switch, direction: _direction, child: child);

  Widget _forms() {
    Widget pane(AuthMode mode, Widget Function() build) {
      if (!_opened.contains(mode)) return const SizedBox.shrink();
      final active = mode == _mode;
      return Offstage(
        offstage: !active,
        child: ExcludeFocus(
          excluding: !active,
          // Always the same wrapper, so the form keeps its state when hidden.
          child: _switchIn(build()),
        ),
      );
    }

    // No height animation here: the form also grows when it shows a hint or
    // an error, and that must be laid out at once so the page can scroll to it.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        pane(
          AuthMode.createAccount,
          () => RegisterForm(
            key: const ValueKey('auth-register-form'),
            onSignIn: () => _show(AuthMode.signIn),
          ),
        ),
        pane(
          AuthMode.signIn,
          () => LoginForm(
            key: const ValueKey('auth-login-form'),
            initialEmail: widget.initialEmail,
            onCreateAccount: () => _show(AuthMode.createAccount),
          ),
        ),
      ],
    );
  }

  Widget _card({required bool roomy}) {
    final pad = roomy ? AppSpace.xl : AppSpace.lg;
    return Container(
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadow.withValues(alpha: AppColors.isDark ? 0.30 : 0.07),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ModeTabs(mode: _mode, onChanged: _show),
          const SizedBox(height: AppSpace.xl),
          _forms(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = _BrandCopy.of(_mode);

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final split = constraints.maxWidth >= AuthPage.splitMinWidth;
            final Widget content = split
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _BrandPanel(copy: copy, switchIn: _switchIn)),
                      Expanded(
                        // Scrolls on its own, so a long form never moves the panel.
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(AppSpace.xxl, 64, AppSpace.xxl, AppSpace.xxl),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 480),
                              child: _arrive(2, _card(roomy: true)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _CompactBrand(copy: copy, switchIn: _switchIn, roomy: constraints.maxWidth >= 600),
                            const SizedBox(height: AppSpace.lg),
                            _arrive(2, _card(roomy: constraints.maxWidth >= 400)),
                          ],
                        ),
                      ),
                    ),
                  );

            return Stack(
              children: [
                Positioned.fill(child: content),
                // Compact theme switch in the upper-right corner; SafeArea
                // keeps it below the status bar.
                const Positioned(top: 4, right: 12, child: DarkModeToggle()),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The page's parts arrive in order when it opens: logo and name first, then
/// the headline, then the form, then the photos. Each fades in while rising.
Widget _arrive(int step, Widget child) => Entrance(
      delay: Duration(milliseconds: 120 + 70 * step),
      duration: const Duration(milliseconds: 320),
      offsetY: 14,
      child: child,
    );

/// Fades and slides its child in each time [animation] runs.
class _SwitchIn extends StatelessWidget {
  const _SwitchIn({required this.animation, required this.direction, required this.child});

  final Animation<double> animation;
  final double direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(begin: Offset(0.06 * direction, 0), end: Offset.zero).animate(curved),
        child: child,
      ),
    );
  }
}

/// "Create account | Log in" with a pill that slides under the active one.
class _ModeTabs extends StatelessWidget {
  const _ModeTabs({required this.mode, required this.onChanged});

  final AuthMode mode;
  final ValueChanged<AuthMode> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget tab(AuthMode value, String label) {
      final selected = value == mode;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: InkWell(
            key: ValueKey('auth-tab-${value.name}'),
            onTap: () => onChanged(value),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: AppMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 250),
                    style: TextStyle(
                      fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                      fontSize: AppTextSize.bodyLarge,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? AppColors.primaryGreen : AppColors.secondaryText,
                    ),
                    child: Text(label, maxLines: 1),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 56,
      padding: const EdgeInsets.all(AppSpace.xs),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: AppMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
            alignment: mode == AuthMode.createAccount
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.35)),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.shadow.withValues(alpha: 0.08),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: Row(
              children: [
                tab(AuthMode.createAccount, l10n.createAccount),
                tab(AuthMode.signIn, l10n.logIn),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The panel's words for one mode.
class _BrandCopy {
  const _BrandCopy(this.headline, this.body, this.highlights);

  final String headline;
  final String body;
  final List<(IconData, String)> highlights;

  static _BrandCopy of(AuthMode mode) => mode == AuthMode.createAccount
      ? _BrandCopy(l10n.authHeadlineCreate, l10n.authBodyCreate, [
          (Icons.handshake_outlined, l10n.authChipLocalBuyers),
          (Icons.trending_up_rounded, l10n.authChipGrowBusiness),
        ])
      : _BrandCopy(l10n.authHeadlineSignIn, l10n.authBodySignIn, [
          (Icons.receipt_long_outlined, l10n.authChipTrackOrders),
          (Icons.local_offer_outlined, l10n.authChipFreshDeals),
        ]);
}

// The panel is drawn in the palette's primary green with its on-primary
// colour, the same pair as the app's primary buttons, in light and dark mode.
Color get _onPanel => AppColors.onPrimary;
Color get _onPanelSoft => AppColors.onPrimary.withValues(alpha: 0.84);

BoxDecoration get _panelDecoration => BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppColors.primaryGreen,
          Color.lerp(AppColors.primaryGreen, AppColors.shadow, 0.30)!,
        ],
      ),
    );

class _LogoTile extends StatelessWidget {
  const _LogoTile({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: BagsakAniLogo(height: size * 0.76),
    );
  }
}

class _Highlights extends StatelessWidget {
  const _Highlights({required this.items});

  final List<(IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        for (final (icon, label) in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(
              color: _onPanel.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: _onPanel.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: _onPanel),
                const SizedBox(width: AppSpace.sm),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.w600,
                      color: _onPanel,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The full-height panel on wide screens.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel({required this.copy, required this.switchIn});

  final _BrandCopy copy;
  final Widget Function(Widget child) switchIn;

  static const List<String> _photos = [
    'assets/images/tomatoes.jpg',
    'assets/images/magoes.jpg',
    'assets/images/carrots.jpg',
  ];

  @override
  Widget build(BuildContext context) {
    Widget circle(double size, double alpha) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _onPanel.withValues(alpha: alpha),
          ),
        );

    return ClipRect(
      child: DecoratedBox(
        decoration: _panelDecoration,
        child: Stack(
          children: [
            Positioned(top: -90, right: -70, child: ExcludeSemantics(child: circle(300, 0.07))),
            Positioned(bottom: -120, left: -90, child: ExcludeSemantics(child: circle(340, 0.05))),
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 40),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight - 80),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _arrive(0, Row(
                              children: [
                                const _LogoTile(size: 64),
                                const SizedBox(width: AppSpace.lg),
                                Flexible(
                                  child: Text(
                                    'BagsakAni',
                                    style: TextStyle(
                                      fontSize: AppTextSize.display,
                                      fontWeight: FontWeight.w700,
                                      color: _onPanel,
                                    ),
                                  ),
                                ),
                              ],
                            )),
                            const SizedBox(height: 40),
                            _arrive(1, switchIn(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Semantics(
                                    header: true,
                                    child: Text(
                                      copy.headline,
                                      style: TextStyle(
                                        fontSize: 38,
                                        height: 1.15,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.5,
                                        color: _onPanel,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpace.lg),
                                  Text(
                                    copy.body,
                                    style: TextStyle(
                                      fontSize: AppTextSize.title,
                                      height: 1.5,
                                      color: _onPanelSoft,
                                    ),
                                  ),
                                  const SizedBox(height: AppSpace.xl),
                                  _Highlights(items: copy.highlights),
                                ],
                              ),
                            )),
                            const SizedBox(height: 40),
                            _arrive(3, ExcludeSemantics(
                              child: Row(
                                children: [
                                  for (int i = 0; i < _photos.length; i++) ...[
                                    if (i > 0) const SizedBox(width: AppSpace.md),
                                    Expanded(
                                      child: AspectRatio(
                                        aspectRatio: 1,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(AppRadius.xl),
                                          child: Image.asset(
                                            _photos[i],
                                            fit: BoxFit.cover,
                                            errorBuilder: (context, error, stackTrace) =>
                                                ColoredBox(color: _onPanel.withValues(alpha: 0.10)),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            )),
                          ],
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
  }
}

/// The short version above the card on phones and small tablets.
class _CompactBrand extends StatelessWidget {
  const _CompactBrand({required this.copy, required this.switchIn, required this.roomy});

  /// Tablets have room for the description; phones show the headline only.
  final bool roomy;
  final _BrandCopy copy;
  final Widget Function(Widget child) switchIn;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Leaves the top-right corner free for the theme switch.
        _arrive(0, Padding(
          padding: const EdgeInsetsDirectional.only(end: 64),
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                const BagsakAniLogo(height: 40, fallbackIcon: Icons.lock_outline),
                const SizedBox(width: AppSpace.md),
                Flexible(
                  child: Text(
                    'BagsakAni',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppTextSize.headline,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryGreen,
                    ),
                  ),
                ),
              ],
            ),
          ),
        )),
        const SizedBox(height: AppSpace.md),
        _arrive(1, ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: DecoratedBox(
            decoration: _panelDecoration,
            child: Padding(
              padding: EdgeInsets.all(roomy ? AppSpace.xl : AppSpace.lg),
              child: switchIn(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        copy.headline,
                        style: TextStyle(
                          fontSize: AppTextSize.headline,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                          color: _onPanel,
                        ),
                      ),
                    ),
                    if (roomy) ...[
                      const SizedBox(height: AppSpace.sm),
                      Text(
                        copy.body,
                        style: TextStyle(fontSize: AppTextSize.body, height: 1.45, color: _onPanelSoft),
                      ),
                    ],
                    const SizedBox(height: AppSpace.md),
                    _Highlights(items: copy.highlights),
                  ],
                ),
              ),
            ),
          ),
        )),
      ],
    );
  }
}
