import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';

import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'data/repositories/assistant_repository.dart';
import 'data/repositories/groq_assistant_repository.dart';
import 'data/repositories/workout_repository.dart';
import 'data/services/coach_copy.dart';
import 'data/services/firestore_service.dart';
import 'data/services/local_storage_service.dart';
import 'features/app/main_shell.dart';
import 'features/app/providers/analysis_provider.dart';
import 'features/app/providers/assistant_provider.dart';
import 'features/app/providers/emg_provider.dart';
import 'features/app/providers/plan_provider.dart';
import 'features/app/providers/theme_provider.dart';
import 'features/app/providers/units_controller.dart';
import 'features/auth/auth_gate.dart';
import 'features/onboarding/providers/onboarding_provider.dart';
import 'firebase_options.dart';

/// DEV ONLY: when `true`, bypass Firebase auth + onboarding and launch straight
/// into the main app. MUST be `false` for the real auth → onboarding → app flow
/// (AuthGate handles routing and per-user data loading).
const bool kSkipOnboarding = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  try {
    await dotenv.load(fileName: 'assets/.env');
  } catch (_) {
    // No .env bundled — offline coach will be used.
  }

  // Resolve the saved theme BEFORE the first frame so the app never flashes the
  // wrong mode. Light is the default; a saved dark preference is honoured.
  AppColors.setMode(await LocalStorageService().loadThemeDark());

  runApp(const FitifyApp());
}

class FitifyApp extends StatelessWidget {
  const FitifyApp({super.key});

  AssistantRepository _buildAssistantRepo() {
    final key = dotenv.maybeGet('GROQ_API_KEY')?.trim() ?? '';
    return key.isEmpty
        ? MockAssistantRepository()
        : GroqAssistantRepository(key);
  }

  @override
  Widget build(BuildContext context) {
    final firestore = FirestoreService();
    final storage = LocalStorageService(firestore: firestore);
    return MultiProvider(
      providers: [
        Provider<WorkoutRepository>(create: (_) => InMemoryWorkoutRepository()),
        ChangeNotifierProvider(create: (_) => ThemeController(storage)),
        ChangeNotifierProvider(create: (_) => UnitsController(storage)),
        ChangeNotifierProvider(create: (_) => OnboardingProvider(storage)),
        ChangeNotifierProvider(
            create: (_) => AnalysisProvider(firestore: firestore)),
        ChangeNotifierProvider(
            create: (_) => EmgProvider(firestore: firestore)),

        // Plan is regenerated whenever the profile changes.
        ChangeNotifierProxyProvider<OnboardingProvider, PlanProvider>(
          create: (_) => PlanProvider(storage),
          update: (_, onb, plan) => plan!..updateProfile(onb.profile),
        ),

        // Assistant gets a personalization brief from the CURRENT user's
        // profile + plan + recent progress (kept short — not the whole history).
        ChangeNotifierProxyProvider2<OnboardingProvider, PlanProvider,
            AssistantProvider>(
          create: (_) =>
              AssistantProvider(_buildAssistantRepo(), firestore: firestore),
          update: (_, onb, plan, assistant) {
            final brief = CoachCopy.assistantBrief(onb.profile, plan.plan);
            final progress = plan.hasPlan
                ? '\n\nRecent activity: day ${plan.currentDay} of 28, '
                    '${plan.completedThisWeek}/${plan.sessionsThisWeek} '
                    'sessions completed this week.'
                : '';
            return assistant!
              ..setContext('$brief$progress', name: onb.profile.name);
          },
        ),
      ],
      child: Consumer<ThemeController>(
        builder: (_, theme, _) => MaterialApp(
          title: 'Fitify',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.current,
          home: kSkipOnboarding ? const MainShell() : const AuthGate(),
        ),
      ),
    );
  }
}
