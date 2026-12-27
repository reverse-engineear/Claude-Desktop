import 'package:material_ui/material_ui.dart';
import 'api.dart';
import 'app_state.dart';
import 'models.dart';
import 'screens/home_shell.dart';
import 'theme.dart';
import 'widgets/common.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ClaudeCloneApp());
}

class ClaudeCloneApp extends StatefulWidget {
  const ClaudeCloneApp({super.key});

  @override
  State<ClaudeCloneApp> createState() => _ClaudeCloneAppState();
}

class _ClaudeCloneAppState extends State<ClaudeCloneApp> {
  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = AppState(ApiClient(defaultApiBase()));
    _state.bootstrap();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  ThemeMode _themeMode(AppSettings settings) {
    return switch (settings.theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: AnimatedBuilder(
        animation: _state,
        builder: (context, _) {
          return MaterialApp(
            title: 'Claude',
            debugShowCheckedModeBanner: false,
            theme: buildTheme(AppColors.light),
            darkTheme: buildTheme(AppColors.dark),
            themeMode: _themeMode(_state.settings),
            builder: (context, child) {
              final lang = _state.settings.language.toLowerCase();
              final rtl = lang.startsWith('ar') || lang.startsWith('he') || lang.startsWith('ur') || lang.startsWith('fa');
              return Directionality(textDirection: rtl ? TextDirection.rtl : TextDirection.ltr, child: child ?? const SizedBox.shrink());
            },
            home: const HomeShell(),
          );
        },
      ),
    );
  }
}
