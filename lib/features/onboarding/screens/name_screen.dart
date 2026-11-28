import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/page_transitions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/app_theme.dart';
import '../providers/onboarding_provider.dart';
import '../widgets/onboarding_scaffold.dart';
import 'completion_screen.dart';

class NameScreen extends StatefulWidget {
  const NameScreen({super.key});

  @override
  State<NameScreen> createState() => _NameScreenState();
}

class _NameScreenState extends State<NameScreen> {
  late final TextEditingController _controller;

  // True while the profile is being saved. Blocks double taps so two
  // completion screens can't be pushed.
  bool _busy = false;

  Future<void> _createPlan() async {
    if (_busy) return;
    setState(() => _busy = true);
    final onb = context.read<OnboardingProvider>();
    var timedOut = false;
    try {
      // The cloud write can wait a long time on weak Wi-Fi. The answers are
      // already cached on the device before that write starts, so after a
      // short wait we carry on rather than leave the user stuck.
      await onb.finish().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      timedOut = true;
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("We couldn't save your plan. Please try again."),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (!mounted) return;
    if (timedOut) {
      // finish() only notifies once the slow write returns. Re-publish the
      // (already complete) profile so AuthGate routes to the main app now;
      // the pending cloud write still finishes in the background.
      onb.updateProfile(onb.profile);
    }
    Navigator.of(context).pushReplacement(fadeRoute(const CompletionScreen()));
  }

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: context.read<OnboardingProvider>().profile.name ?? '',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<OnboardingProvider>();
    final name = p.profile.name?.trim() ?? '';
    return OnboardingScaffold(
      step: 11,
      totalSteps: 11,
      title: 'What should we call you?',
      subtitle: 'Last step: let’s personalize your experience.',
      buttonLabel: 'Create My Plan',
      canProceed: name.isNotEmpty,
      busy: _busy,
      onNext: _createPlan,
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          controller: _controller,
          enabled: !_busy,
          onChanged: (v) => context.read<OnboardingProvider>().setName(v),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (name.isNotEmpty) _createPlan();
          },
          textCapitalization: TextCapitalization.words,
          style: AppTextStyles.title.copyWith(color: AppColors.onbTextDark),
          cursorColor: AppColors.onbPrimary,
          decoration: InputDecoration(
            hintText: 'Your name',
            hintStyle: AppTextStyles.body.copyWith(
              color: AppColors.onbTextGrey,
            ),
            filled: true,
            fillColor: AppColors.onbCard,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 18,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              borderSide: const BorderSide(color: AppColors.onbBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              borderSide: const BorderSide(color: AppColors.onbBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              borderSide: const BorderSide(
                color: AppColors.onbPrimary,
                width: 2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
