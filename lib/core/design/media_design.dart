import 'package:flutter/material.dart';

/// Shared geometry for consumption, account and administration surfaces.
/// Colors and typography are inherited from the server/profile theme.
abstract final class MediaDesign {
  static const space2 = 4.0;
  static const space3 = 8.0;
  static const space4 = 12.0;
  static const space5 = 16.0;
  static const space6 = 24.0;
  static const space7 = 32.0;
  static const radius = 12.0;
  static const desktop = 760.0;
  static const controlHeight = 44.0;
  static const posterWidth = 136.0;
  static double adaptivePosterWidth(double width) => (width / 6.5).clamp(112.0, 204.0).toDouble();
  static const posterRatio = 2 / 3;
  static const albumRatio = 1.0;
  static const episodeRatio = 16 / 9;

  static double pageInset(double width) => width >= desktop ? space6 : space5;
  static double homeHero(double width, double height, {String size = 'medium'}) {
    final base = (width * .34)
      .clamp(240.0, (height * .40).clamp(240.0, 360.0)).toDouble();
    final factor = switch (size) {
      'small' => .8,
      'large' => 1.2,
      _ => 1.0,
    };
    return (base * factor).clamp(200.0, 432.0).toDouble();
  }
  static Duration motion(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero : const Duration(milliseconds: 180);

  static BorderRadius panelCorners(ThemeData theme) {
    final shape = theme.cardTheme.shape;
    return shape is RoundedRectangleBorder
      ? shape.borderRadius.resolve(TextDirection.ltr)
      : BorderRadius.circular(radius);
  }

  static ThemeData components(ThemeData theme, {double? controlRadius}) {
    final colors = theme.colorScheme;
    final controlCorners = BorderRadius.circular(controlRadius ?? radius);
    final shape = RoundedRectangleBorder(borderRadius: panelCorners(theme));
    return theme.copyWith(
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: colors.surfaceContainerHigh,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: space5, vertical: space4),
        border: OutlineInputBorder(borderRadius: controlCorners,
          borderSide: BorderSide(color: colors.outlineVariant)),
        enabledBorder: OutlineInputBorder(borderRadius: controlCorners,
          borderSide: BorderSide(color: colors.outlineVariant)),
      ),
      dialogTheme: DialogThemeData(shape: shape, backgroundColor: colors.surface),
      popupMenuTheme: PopupMenuThemeData(shape: shape, color: colors.surface),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 900),
        decoration: BoxDecoration(color: colors.inverseSurface,
          borderRadius: controlCorners),
        textStyle: TextStyle(color: colors.onInverseSurface),
      ),
      dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
    );
  }
}

/// An action is never inferred to be permitted from discovery metadata.
/// Hidden capabilities must not render a label or tooltip.
enum MediaActionState { available, unavailable, notConfigured, notImplemented, forbidden, hidden }

class MediaAction extends StatelessWidget {
  const MediaAction({super.key, required this.label, required this.icon,
    required this.state, this.reason, this.onPressed, this.primary = false});
  final String label;
  final IconData icon;
  final MediaActionState state;
  final String? reason;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    if (state == MediaActionState.hidden) return const SizedBox.shrink();
    final enabled = state == MediaActionState.available && onPressed != null;
    final button = primary
        ? FilledButton.icon(onPressed: enabled ? onPressed : null,
            icon: Icon(icon, size: 18), label: Text(label))
        : OutlinedButton.icon(onPressed: enabled ? onPressed : null,
            icon: Icon(icon, size: 18), label: Text(label));
    if (enabled || reason == null) return button;
    return Semantics(enabled: false, hint: reason, child: button);
  }
}

class MediaSection extends StatelessWidget {
  const MediaSection({super.key, required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
        if (trailing != null) trailing!,
      ]),
      const SizedBox(height: MediaDesign.space4),
      child,
    ],
  );
}

class MediaStatus extends StatelessWidget {
  const MediaStatus({super.key, required this.message, this.retry, this.loading = false});
  final String message;
  final VoidCallback? retry;
  final bool loading;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: MediaDesign.space6),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (loading) const LinearProgressIndicator(),
      Text(message, style: Theme.of(context).textTheme.bodyMedium),
      if (retry != null) TextButton(onPressed: retry, child: Text(MaterialLocalizations.of(context).okButtonLabel)),
    ]),
  );
}

/// Common shell for personal settings and server administration. The caller
/// supplies the allowed destinations and their handlers; this widget does not
/// grant access or apply its own theme.
class MediaSettingsLayout extends StatelessWidget {
  const MediaSettingsLayout({
    super.key,
    required this.title,
    required this.sections,
    required this.selected,
    required this.onSelected,
    required this.content,
    this.showSectionTitle = true,
  });

  final String title;
  final List<(String, IconData)> sections;
  final int selected;
  final ValueChanged<int> onSelected;
  final Widget content;
  final bool showSectionTitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= MediaDesign.desktop;
      final panel = ListView(
        padding: EdgeInsets.all(MediaDesign.pageInset(constraints.maxWidth)),
        children: [
          if (!wide) ...[
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: MediaDesign.space4),
            DropdownButton<int>(
              value: selected,
              isExpanded: true,
              items: [
                for (var index = 0; index < sections.length; index++)
                  DropdownMenuItem(
                    value: index,
                    child: Text(sections[index].$1),
                  ),
              ],
              onChanged: (index) {
                if (index != null) onSelected(index);
              },
            ),
            const SizedBox(height: MediaDesign.space5),
          ],
          if (showSectionTitle) ...[
            Text(sections[selected].$1, style: theme.textTheme.headlineSmall),
            const SizedBox(height: MediaDesign.space6),
          ],
          SizedBox(width: double.infinity, child: content),
        ],
      );
      if (!wide) return panel;
      return Row(children: [
        SizedBox(
          width: 224,
          child: Material(
            color: colors.surface,
            child: ListView(
              padding: const EdgeInsets.all(MediaDesign.space4),
              children: [
                Padding(
                  padding: const EdgeInsets.all(MediaDesign.space4),
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                for (var index = 0; index < sections.length; index++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MediaDesign.space2),
                    child: ListTile(
                      selected: index == selected,
                      selectedTileColor: colors.primary.withValues(alpha: .12),
                      shape: RoundedRectangleBorder(
                        borderRadius: MediaDesign.panelCorners(theme),
                      ),
                      leading: Icon(sections[index].$2),
                      title: Text(sections[index].$1),
                      onTap: () => onSelected(index),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: panel),
      ]);
    });
  }
}


/// Scale only the artwork, so hover never shifts neighbouring cards.
class MediaPosterHover extends StatefulWidget {
  const MediaPosterHover({super.key, required this.child, this.overlay, this.duration});
  final Widget child;
  final Widget? overlay;
  final Duration? duration;

  @override
  State<MediaPosterHover> createState() => _MediaPosterHoverState();
}

class _MediaPosterHoverState extends State<MediaPosterHover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero
      : widget.duration ?? MediaDesign.motion(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: ClipRRect(
        borderRadius: MediaDesign.panelCorners(Theme.of(context)),
        child: Stack(fit: StackFit.expand, children: [
          AnimatedScale(scale: _hovered && duration != Duration.zero ? 1.045 : 1,
            duration: duration, curve: Curves.easeOutCubic, child: widget.child),
          if (widget.overlay != null)
            Positioned(top: 4, right: 4, child: widget.overlay!),
        ]),
      ),
    );
  }
}
