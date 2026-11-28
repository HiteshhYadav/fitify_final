import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/models/onboarding_enums.dart';
import '../../../data/services/plan_engine.dart';
import '../../onboarding/providers/onboarding_provider.dart';
import '../providers/units_controller.dart';
import '../widgets/app_widgets.dart';

class EditPreferencesScreen extends StatefulWidget {
  const EditPreferencesScreen({super.key});

  @override
  State<EditPreferencesScreen> createState() => _EditPreferencesScreenState();
}

class _EditPreferencesScreenState extends State<EditPreferencesScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _heightCtrl;
  late TextEditingController _currentWeightCtrl;
  late TextEditingController _targetWeightCtrl;

  Gender? _gender;
  BodyShape? _bodyShape;
  DesiredShape? _desiredShape;
  WorkoutRecency? _recency;
  WorkoutIntensity? _intensity;
  final List<FitnessGoal> _goals = [];
  final List<Activity> _activities = [];

  // Body metrics are typed in the user's chosen units (Settings > Units) and
  // stored in cm / kg. Imperial height is whole inches.
  late final bool _imperial;
  static const _kgPerLb = 0.45359237;
  static const _cmPerIn = 2.54;
  // Initial field text, so an untouched field keeps its exact stored value
  // (converting to inches and back would otherwise round it).
  late final String _heightInit;
  late final String _currentInit;
  late final String _targetInit;

  bool _saving = false;

  String _toHeightText(int? cm) => cm == null
      ? ''
      : (_imperial ? (cm / _cmPerIn).round() : cm).toString();
  String _toWeightText(int? kg) => kg == null
      ? ''
      : (_imperial ? (kg / _kgPerLb).round() : kg).toString();

  @override
  void initState() {
    super.initState();
    final p = context.read<OnboardingProvider>().profile;
    _imperial = context.read<UnitsController>().imperial;
    _heightInit = _toHeightText(p.heightCm);
    _currentInit = _toWeightText(p.currentWeightKg);
    _targetInit = _toWeightText(p.targetWeightKg);
    _nameCtrl = TextEditingController(text: p.name ?? '');
    _heightCtrl = TextEditingController(text: _heightInit);
    _currentWeightCtrl = TextEditingController(text: _currentInit);
    _targetWeightCtrl = TextEditingController(text: _targetInit);
    _gender = p.gender;
    _bodyShape = p.currentBodyShape;
    _desiredShape = p.desiredBodyShape;
    _recency = p.lastWorkout;
    _intensity = p.intensity;
    _goals.addAll(p.goals);
    _activities.addAll(p.activities);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _heightCtrl.dispose();
    _currentWeightCtrl.dispose();
    _targetWeightCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  /// Parses a height field to cm. Null when empty or out of 100-250 cm.
  /// [ok] is false only when the field has text that isn't valid.
  ({int? cm, bool ok}) _parseHeight() {
    final text = _heightCtrl.text.trim();
    if (text.isEmpty) return (cm: null, ok: true);
    if (text == _heightInit) {
      return (cm: context.read<OnboardingProvider>().profile.heightCm, ok: true);
    }
    final v = int.tryParse(text);
    if (v == null) return (cm: null, ok: false);
    final cm = _imperial ? (v * _cmPerIn).round() : v;
    return (cm: cm, ok: cm >= 100 && cm <= 250);
  }

  ({int? kg, bool ok}) _parseWeight(
      TextEditingController ctrl, String init, int? stored) {
    final text = ctrl.text.trim();
    if (text.isEmpty) return (kg: null, ok: true);
    if (text == init) return (kg: stored, ok: true);
    final v = int.tryParse(text);
    if (v == null) return (kg: null, ok: false);
    final kg = _imperial ? (v * _kgPerLb).round() : v;
    return (kg: kg, ok: kg >= 30 && kg <= 300);
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _snack('Please enter your name.');
      return;
    }
    final onb = context.read<OnboardingProvider>();
    final stored = onb.profile;
    final height = _parseHeight();
    if (!height.ok) {
      _snack(_imperial
          ? 'Height must be between 40 and 98 inches.'
          : 'Height must be between 100 and 250 cm.');
      return;
    }
    final current = _parseWeight(
        _currentWeightCtrl, _currentInit, stored.currentWeightKg);
    final target =
        _parseWeight(_targetWeightCtrl, _targetInit, stored.targetWeightKg);
    if (!current.ok || !target.ok) {
      _snack(_imperial
          ? 'Weight must be between 66 and 661 lb.'
          : 'Weight must be between 30 and 300 kg.');
      return;
    }

    setState(() => _saving = true);
    onb.updateProfile(stored.copyWith(
      name: name,
      gender: _gender,
      currentBodyShape: _bodyShape,
      desiredBodyShape: _desiredShape,
      heightCm: height.cm ?? stored.heightCm,
      currentWeightKg: current.kg ?? stored.currentWeightKg,
      targetWeightKg: target.kg ?? stored.targetWeightKg,
      lastWorkout: _recency,
      intensity: _intensity,
      goals: _goals,
      activities: _activities,
    ));
    try {
      // The plan regenerates as soon as the profile updates; this awaits the
      // device + cloud save. A slow network shouldn't trap the user here: the
      // device copy is written first and the cloud write finishes later.
      await onb.finish().timeout(const Duration(seconds: 8));
    } catch (_) {
      // Timeout or a failed cloud write: the change is applied and cached on
      // this device either way.
    }
    if (!mounted) return;
    _snack('Saved. Your upcoming workouts were updated.');
    Navigator.of(context).pop();
  }

  /// True when any field differs from what is saved on the profile.
  bool get _hasUnsavedChanges {
    final p = context.read<OnboardingProvider>().profile;
    bool same<T>(List<T> a, List<T> b) =>
        a.length == b.length && a.every(b.contains);
    return _nameCtrl.text.trim() != (p.name ?? '').trim() ||
        _heightCtrl.text.trim() != _heightInit ||
        _currentWeightCtrl.text.trim() != _currentInit ||
        _targetWeightCtrl.text.trim() != _targetInit ||
        _gender != p.gender ||
        _bodyShape != p.currentBodyShape ||
        _desiredShape != p.desiredBodyShape ||
        _recency != p.lastWorkout ||
        _intensity != p.intensity ||
        !same(_goals, p.goals) ||
        !same(_activities, p.activities);
  }

  /// Back (button or system gesture): ask first when edits would be lost.
  Future<void> _confirmLeave() async {
    if (_saving) return;
    if (!_hasUnsavedChanges) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Discard changes?', style: AppTextStyles.title),
        content: Text('Your edits have not been saved.',
            style: AppTextStyles.body.copyWith(color: AppColors.textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Keep editing',
                  style: AppTextStyles.label
                      .copyWith(color: AppColors.textSecondary))),
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text('Discard',
                  style: AppTextStyles.label.copyWith(color: AppColors.danger))),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
          children: [
            // Header
            Row(
              children: [
                Semantics(
                  button: true,
                  label: 'Back',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _confirmLeave,
                    // 44x44 hit area around the 36pt visual chip.
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.arrow_back_ios_new_rounded,
                              size: 16, color: AppColors.textSecondary),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Edit Preferences',
                      style: AppTextStyles.heading),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _saving ? null : _save,
                  child: Container(
                    constraints:
                        const BoxConstraints(minWidth: 64, minHeight: 44),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : Text('Save',
                            style: AppTextStyles.label.copyWith(
                                color: Colors.white, fontSize: 14)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),

            // ── PROFILE INFO ──────────────────────────────────────────────
            _SectionHeader('Profile Info'),
            DarkCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _AppField(
                    label: 'Full name',
                    controller: _nameCtrl,
                    keyboardType: TextInputType.text,
                    icon: Icons.person_outline_rounded,
                  ),
                  _divider(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Gender',
                            style: AppTextStyles.caption.copyWith(
                                color: AppColors.textTertiary, fontSize: 11)),
                        const SizedBox(height: 10),
                        _ChipRow<Gender>(
                          values: Gender.values,
                          selected: _gender,
                          label: (g) => g.label,
                          onTap: (g) => setState(() => _gender = g),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // ── BODY & METRICS ────────────────────────────────────────────
            _SectionHeader('Body & Metrics'),
            DarkCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _AppField(
                    label: _imperial ? 'Height (inches)' : 'Height (cm)',
                    controller: _heightCtrl,
                    keyboardType: TextInputType.number,
                    icon: Icons.straighten_rounded,
                    suffix: _imperial ? 'in' : 'cm',
                  ),
                  _divider(),
                  _AppField(
                    label: _imperial
                        ? 'Current weight (lb)'
                        : 'Current weight (kg)',
                    controller: _currentWeightCtrl,
                    keyboardType: TextInputType.number,
                    icon: Icons.monitor_weight_outlined,
                    suffix: _imperial ? 'lb' : 'kg',
                  ),
                  _divider(),
                  _AppField(
                    label: _imperial
                        ? 'Target weight (lb)'
                        : 'Target weight (kg)',
                    controller: _targetWeightCtrl,
                    keyboardType: TextInputType.number,
                    icon: Icons.flag_outlined,
                    suffix: _imperial ? 'lb' : 'kg',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _ExpandableCard(
              label: 'Current body shape',
              value: _bodyShape?.label ?? 'Not set',
              icon: Icons.accessibility_new_rounded,
              child: _ChipRow<BodyShape>(
                values: BodyShape.values,
                selected: _bodyShape,
                label: (b) => b.label,
                onTap: (b) => setState(() => _bodyShape = b),
              ),
            ),
            const SizedBox(height: 12),
            _ExpandableCard(
              label: 'Desired body shape',
              value: _desiredShape?.label ?? 'Not set',
              icon: Icons.star_outline_rounded,
              child: _ChipRow<DesiredShape>(
                values: DesiredShape.values,
                selected: _desiredShape,
                label: (d) => d.label,
                onTap: (d) => setState(() => _desiredShape = d),
              ),
            ),
            const SizedBox(height: 24),

            // ── WORKOUT DETAILS ───────────────────────────────────────────
            _SectionHeader('Workout Details'),
            _ExpandableCard(
              label: 'Last workout recency',
              value: _recency?.label ?? 'Not set',
              icon: Icons.calendar_month_rounded,
              child: _ChipRow<WorkoutRecency>(
                values: WorkoutRecency.values,
                selected: _recency,
                label: (r) => r.label,
                onTap: (r) => setState(() => _recency = r),
              ),
            ),
            const SizedBox(height: 12),
            _ExpandableCard(
              label: 'Workout intensity',
              value: _intensity?.label ?? 'Not set',
              icon: Icons.bolt_rounded,
              child: Column(
                children: [
                  for (final wi in WorkoutIntensity.values) ...[
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _intensity = wi),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Icon(wi.icon,
                                size: 18,
                                color: _intensity == wi
                                    ? AppColors.accent
                                    : AppColors.textTertiary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(wi.label,
                                      style: AppTextStyles.label.copyWith(
                                        fontSize: 14,
                                        color: _intensity == wi
                                            ? AppColors.textPrimary
                                            : AppColors.textSecondary,
                                      )),
                                  Text(PlanEngine.scheduleLine(wi, _recency),
                                      style: AppTextStyles.caption.copyWith(
                                          color: AppColors.textTertiary,
                                          fontSize: 11)),
                                ],
                              ),
                            ),
                            if (_intensity == wi)
                              Icon(Icons.check_circle_rounded,
                                  color: AppColors.accent, size: 18),
                          ],
                        ),
                      ),
                    ),
                    if (wi != WorkoutIntensity.values.last)
                      Divider(
                          color: AppColors.border.withValues(alpha: 0.4),
                          height: 1),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),

            // ── GOALS & ACTIVITIES ────────────────────────────────────────
            _SectionHeader('Goals & Activities'),
            _ExpandableCard(
              label: 'Fitness goals',
              value: _goals.isEmpty
                  ? 'None selected'
                  : _goals.map((g) => g.label).join(', '),
              icon: Icons.auto_awesome_rounded,
              child: _MultiChipRow<FitnessGoal>(
                values: FitnessGoal.values,
                selected: _goals,
                label: (g) => g.label,
                onToggle: (g) => setState(() {
                  _goals.contains(g) ? _goals.remove(g) : _goals.add(g);
                }),
              ),
            ),
            const SizedBox(height: 12),
            _ExpandableCard(
              label: 'Favourite activities',
              value: _activities.isEmpty
                  ? 'None selected'
                  : _activities.map((a) => a.label).join(', '),
              icon: Icons.fitness_center_rounded,
              child: _MultiChipRow<Activity>(
                values: Activity.values,
                selected: _activities,
                label: (a) => a.label,
                onToggle: (a) => setState(() {
                  _activities.contains(a)
                      ? _activities.remove(a)
                      : _activities.add(a);
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _divider() =>
      Divider(height: 1, color: AppColors.border.withValues(alpha: 0.5));
}

// ─────────────────────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        title.toUpperCase(),
        style: AppTextStyles.caption.copyWith(
          color: AppColors.textTertiary,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          fontSize: 11,
        ),
      ),
    );
  }
}

class _AppField extends StatelessWidget {
  const _AppField({
    required this.label,
    required this.controller,
    required this.keyboardType,
    required this.icon,
    this.suffix,
  });
  final String label;
  final TextEditingController controller;
  final TextInputType keyboardType;
  final IconData icon;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.textTertiary),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboardType,
              inputFormatters: keyboardType == TextInputType.number
                  ? [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ]
                  : null,
              textCapitalization: keyboardType == TextInputType.text
                  ? TextCapitalization.words
                  : TextCapitalization.none,
              cursorColor: AppColors.accent,
              style: AppTextStyles.body
                  .copyWith(color: AppColors.textPrimary, fontSize: 15),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary, fontSize: 12),
                suffixText: suffix,
                suffixStyle: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary),
                border: InputBorder.none,
                focusedBorder: InputBorder.none,
                enabledBorder: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandableCard extends StatefulWidget {
  const _ExpandableCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.child,
  });
  final String label;
  final String value;
  final IconData icon;
  final Widget child;

  @override
  State<_ExpandableCard> createState() => _ExpandableCardState();
}

class _ExpandableCardState extends State<_ExpandableCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return DarkCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(widget.icon, size: 18, color: AppColors.textTertiary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.label,
                            style: AppTextStyles.caption.copyWith(
                                color: AppColors.textTertiary, fontSize: 11)),
                        const SizedBox(height: 2),
                        Text(widget.value,
                            style: AppTextStyles.title
                                .copyWith(fontSize: 14.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    _open
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: AppColors.textTertiary,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...[
            Divider(
                height: 1,
                color: AppColors.border.withValues(alpha: 0.5)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: widget.child,
            ),
          ],
        ],
      ),
    );
  }
}

// Single-select chip row
class _ChipRow<T> extends StatelessWidget {
  const _ChipRow({
    required this.values,
    required this.selected,
    required this.label,
    required this.onTap,
  });
  final List<T> values;
  final T? selected;
  final String Function(T) label;
  final void Function(T) onTap;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final v in values)
          GestureDetector(
            onTap: () => onTap(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: selected == v
                    ? AppColors.accent
                    : AppColors.surfaceHighlight,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected == v
                      ? AppColors.accent
                      : Colors.transparent,
                ),
              ),
              child: Text(
                label(v),
                style: AppTextStyles.caption.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected == v
                      ? Colors.white
                      : AppColors.textSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// Multi-select chip row
class _MultiChipRow<T> extends StatelessWidget {
  const _MultiChipRow({
    required this.values,
    required this.selected,
    required this.label,
    required this.onToggle,
  });
  final List<T> values;
  final List<T> selected;
  final String Function(T) label;
  final void Function(T) onToggle;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final v in values)
          GestureDetector(
            onTap: () => onToggle(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: selected.contains(v)
                    ? AppColors.accent
                    : AppColors.surfaceHighlight,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected.contains(v)
                      ? AppColors.accent
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (selected.contains(v)) ...[
                    const Icon(Icons.check_rounded,
                        size: 12, color: Colors.white),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    label(v),
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: selected.contains(v)
                          ? Colors.white
                          : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
