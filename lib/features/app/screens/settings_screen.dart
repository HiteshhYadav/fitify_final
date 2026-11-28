import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/services/firestore_service.dart';
import '../providers/theme_provider.dart';
import '../providers/units_controller.dart';
import '../widgets/app_widgets.dart';
import 'info_screens.dart';
import 'edit_preferences_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Asks first, then ends the Firebase (and Google) session. The root
  /// AuthGate reacts to the auth-state change: it clears every per-user
  /// provider and shows Login. Pop back so that gate becomes visible;
  /// reopening the app will NOT auto-sign-in.
  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Sign out?', style: AppTextStyles.title),
        content: Text(
          'Your plan and progress stay saved to your account.',
          style: AppTextStyles.body.copyWith(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel',
                style: AppTextStyles.label
                    .copyWith(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Sign Out',
                style: AppTextStyles.label.copyWith(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await FirestoreService().signOut();
    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _showAbout(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Fitify', style: AppTextStyles.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version 1.0.0',
                style: AppTextStyles.body
                    .copyWith(color: AppColors.textSecondary)),
            const SizedBox(height: 6),
            Text('Capstone project, Thapar Institute',
                style: AppTextStyles.body
                    .copyWith(color: AppColors.textSecondary)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('OK',
                style: AppTextStyles.label.copyWith(color: AppColors.accent)),
          ),
        ],
      ),
    );
  }

  void _go(BuildContext context, Widget screen) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final units = context.watch<UnitsController>();
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Back',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    // 44x44 hit area; glyph kept flush with the list edge.
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child:
                            Icon(Icons.arrow_back_ios_new_rounded, size: 22),
                      ),
                    ),
                  ),
                ),
                Text('Settings', style: AppTextStyles.heading),
              ],
            ),
            const SizedBox(height: 24),
            _group('Account', [
              _Row(
                icon: Icons.person_outline_rounded,
                label: 'Edit Preferences',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const EditPreferencesScreen()),
                ),
              ),
              _Row(
                  icon: Icons.workspace_premium_outlined,
                  label: 'Subscription',
                  trailing: 'Free',
                  last: true,
                  onTap: () => _go(context, const SubscriptionScreen())),
            ]),
            const SizedBox(height: 18),
            _group('Preferences', [
              _Row(
                  icon: Icons.straighten_rounded,
                  label: 'Units',
                  trailing: units.label,
                  onTap: () => context.read<UnitsController>().toggle()),
              _SwitchRow(
                icon: theme.isDark
                    ? Icons.dark_mode_rounded
                    : Icons.dark_mode_outlined,
                label: 'Dark Mode',
                subtitle: theme.isDark ? 'Premium dark' : 'Currently Light',
                value: theme.isDark,
                last: true,
                onChanged: (v) => context.read<ThemeController>().setDark(v),
              ),
            ]),
            const SizedBox(height: 18),
            _group('Support', [
              _Row(
                  icon: Icons.help_outline_rounded,
                  label: 'Help & FAQ',
                  onTap: () => _go(context, const HelpFaqScreen())),
              _Row(
                  icon: Icons.lock_outline_rounded,
                  label: 'Privacy Policy',
                  onTap: () => _go(context, const PrivacyPolicyScreen())),
              _Row(
                  icon: Icons.info_outline_rounded,
                  label: 'About',
                  trailing: 'v1.0.0',
                  last: true,
                  onTap: () => _showAbout(context)),
            ]),
            const SizedBox(height: 24),
            Center(
              child: TextButton(
                onPressed: () => _confirmSignOut(context),
                child: Text('Sign Out',
                    style: AppTextStyles.label.copyWith(color: AppColors.danger)),
              ),
            ),
          ],
        ),
      ),
    );
  }


  Widget _group(String title, List<Widget> rows) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(title.toUpperCase(),
              style: AppTextStyles.caption.copyWith(
                color: AppColors.textTertiary,
                letterSpacing: 0.6,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              )),
        ),
        DarkCard(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(children: rows),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.icon,
      required this.label,
      this.trailing,
      this.onTap,
      this.last = false});
  final IconData icon;
  final String label;
  final String? trailing;
  final VoidCallback? onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(
                bottom: BorderSide(color: AppColors.border, width: 0.6)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 22, color: AppColors.textPrimary),
          const SizedBox(width: 14),
          Expanded(
              child: Text(label, style: AppTextStyles.title.copyWith(fontSize: 15.5))),
          if (trailing != null) ...[
            Text(trailing!,
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary)),
            const SizedBox(width: 6),
          ],
          Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
        ],
      ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.last = false,
  });
  final IconData icon;
  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(
                bottom: BorderSide(color: AppColors.border, width: 0.6)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 22, color: AppColors.textPrimary),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppTextStyles.title.copyWith(fontSize: 15.5)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textTertiary, fontSize: 12)),
                ],
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: AppColors.accent,
          ),
        ],
      ),
    );
  }
}
