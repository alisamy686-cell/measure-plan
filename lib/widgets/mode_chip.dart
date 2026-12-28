import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';

/// SIMPLE / PRO indicator. Tap to switch (DESIGN_SYSTEM.md §6 Navigation).
class ModeChip extends StatelessWidget {
  const ModeChip({super.key});

  Future<void> _pick(BuildContext context) async {
    final s = AppSettings.instance;
    final m = await showModalBottomSheet<AppMode>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Working mode', style: AppText.h2),
            const SizedBox(height: 4),
            Text('Your projects stay exactly the same in both modes.', style: AppText.caption),
            const SizedBox(height: 12),
            _option(c, AppMode.simple, s.mode, Icons.touch_app_outlined, 'Simple',
                'Guided steps and the most used tools. No technical terms.'),
            const SizedBox(height: 8),
            _option(c, AppMode.pro, s.mode, Icons.architecture, 'Professional',
                'All tools: angles, wall thickness, closure correction, CAD export.'),
          ]),
        ),
      ),
    );
    if (m != null) s.setMode(m);
  }

  Widget _option(BuildContext c, AppMode m, AppMode current, IconData icon, String title, String text) {
    final on = m == current;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.pop(c, m),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface3,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? AppColors.gold : AppColors.outline, width: on ? 2 : 1),
        ),
        child: Row(children: [
          Icon(icon, color: on ? AppColors.goldLight : AppColors.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.title),
              Text(text, style: AppText.caption),
            ]),
          ),
          if (on) const Icon(Icons.check_circle, color: AppColors.gold),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) {
        final pro = AppSettings.instance.isPro;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Tooltip(
            message: 'Switch Simple / Professional mode',
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => _pick(context),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.gold),
                ),
                child: Text(pro ? 'PRO' : 'SIMPLE',
                    style: AppText.label.copyWith(color: AppColors.goldLight)),
              ),
            ),
          ),
        );
      },
    );
  }
}
