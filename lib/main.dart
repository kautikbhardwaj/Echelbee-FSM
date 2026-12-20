import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import 'fsm_backend.dart';
import 'primary_data_store.dart';
import 'workflow_portal.dart';
import 'workflow_insights.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import 'attendance_policy.dart';
import 'attendance_archive.dart';
import 'admin_features.dart';
import 'admin_communications.dart';
import 'admin_voice_assistant.dart';
import 'voice_capture_stub.dart'
    if (dart.library.js_interop) 'voice_capture_web.dart'
    as voice;
import 'android_app_updates.dart';
import 'employee_lifecycle.dart';
import 'field_operations.dart';
import 'firebase_options.dart';
import 'firestore_error_messages.dart';
import 'machine_service_history.dart';
import 'location_fetch_requests.dart';
import 'location_policy.dart';
import 'background_access_setup.dart';
import 'work_order_policy.dart';
import 'payroll_center.dart';
import 'payroll_payslip.dart';
import 'sales_center.dart';
import 'trash_center.dart';

part 'password_sign_in.dart';

const _supportEmail = 'support@echelbee.in';
const _secureStorage = FlutterSecureStorage();
const _employeeSessionLease = Duration(hours: 24);
const _employeeAppVersion = '1.1.60+77';

String _createSessionId() {
  final random = math.Random.secure();
  return List.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

enum _PortalTheme { elegantLight, elegantDark, simpleLight, simpleDark }

final ValueNotifier<_PortalTheme> _portalTheme = ValueNotifier(
  _PortalTheme.elegantLight,
);
const _defaultPortalTextScale = 1.113;
final ValueNotifier<double> _portalTextScale = ValueNotifier(
  _defaultPortalTextScale,
);

class _PortalThemePalette {
  const _PortalThemePalette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.onSecondary,
    required this.tertiary,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.surfaceContainer,
    required this.header,
    required this.headerText,
    required this.sidebar,
    required this.sidebarText,
    required this.sidebarSelected,
    required this.sidebarSelectedText,
    required this.isElegant,
  });

  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color onSecondary;
  final Color tertiary;
  final Color onSurface;
  final Color onSurfaceVariant;
  final Color outline;
  final Color surfaceContainer;
  final Color header;
  final Color headerText;
  final Color sidebar;
  final Color sidebarText;
  final Color sidebarSelected;
  final Color sidebarSelectedText;
  final bool isElegant;
}

const _portalPalettes = <_PortalTheme, _PortalThemePalette>{
  _PortalTheme.elegantLight: _PortalThemePalette(
    brightness: Brightness.light,
    background: Color(0xFFF7F5F0),
    surface: Color(0xFFFFFEFA),
    primary: Color(0xFFB05A32),
    onPrimary: Colors.white,
    secondary: Color(0xFFF5E3D7),
    onSecondary: Color(0xFF4D281B),
    tertiary: Color(0xFF8A4B31),
    onSurface: Color(0xFF272D2B),
    onSurfaceVariant: Color(0xFF747B73),
    outline: Color(0xFFE4DFD4),
    surfaceContainer: Color(0xFFEFECE3),
    header: Color(0xFFFCFAF6),
    headerText: Color(0xFF302923),
    sidebar: Color(0xFFFFFEFA),
    sidebarText: Color(0xFF747B73),
    sidebarSelected: Color(0xFFF5E3D7),
    sidebarSelectedText: Color(0xFF803F28),
    isElegant: true,
  ),
  _PortalTheme.elegantDark: _PortalThemePalette(
    brightness: Brightness.dark,
    background: Color(0xFF1C1C19),
    surface: Color(0xFF272823),
    primary: Color(0xFFF0A278),
    onPrimary: Color(0xFF2A1A12),
    secondary: Color(0xFF4A3026),
    onSecondary: Color(0xFFF6E1D3),
    tertiary: Color(0xFFD87A4B),
    onSurface: Color(0xFFF0EDE4),
    onSurfaceVariant: Color(0xFFB4B1A6),
    outline: Color(0xFF46463D),
    surfaceContainer: Color(0xFF34342E),
    header: Color(0xFF171815),
    headerText: Color(0xFFF0EDE4),
    sidebar: Color(0xFF272823),
    sidebarText: Color(0xFFB4B1A6),
    sidebarSelected: Color(0xFF4A3026),
    sidebarSelectedText: Color(0xFFF0A278),
    isElegant: true,
  ),
  _PortalTheme.simpleLight: _PortalThemePalette(
    brightness: Brightness.light,
    background: Color(0xFFF4F6FA),
    surface: Colors.white,
    primary: Color(0xFF3569C8),
    onPrimary: Colors.white,
    secondary: Color(0xFFE7EEF9),
    onSecondary: Color(0xFF27436F),
    tertiary: Color(0xFF398DA8),
    onSurface: Color(0xFF252B36),
    onSurfaceVariant: Color(0xFF687385),
    outline: Color(0xFFDCE2EB),
    surfaceContainer: Color(0xFFEDF1F6),
    header: Colors.white,
    headerText: Color(0xFF252B36),
    sidebar: Colors.white,
    sidebarText: Color(0xFF4C5668),
    sidebarSelected: Color(0xFFEAF0FA),
    sidebarSelectedText: Color(0xFF285AB3),
    isElegant: false,
  ),
  _PortalTheme.simpleDark: _PortalThemePalette(
    brightness: Brightness.dark,
    background: Color(0xFF171B22),
    surface: Color(0xFF222833),
    primary: Color(0xFF8BAFF4),
    onPrimary: Color(0xFF17243D),
    secondary: Color(0xFF303B4E),
    onSecondary: Color(0xFFDCE7FC),
    tertiary: Color(0xFF72BCD2),
    onSurface: Color(0xFFE9EDF4),
    onSurfaceVariant: Color(0xFFAAB4C3),
    outline: Color(0xFF3B4554),
    surfaceContainer: Color(0xFF2B3340),
    header: Color(0xFF1B2028),
    headerText: Color(0xFFE9EDF4),
    sidebar: Color(0xFF202630),
    sidebarText: Color(0xFFCAD2DE),
    sidebarSelected: Color(0xFF303B4E),
    sidebarSelectedText: Color(0xFF9BB9F3),
    isElegant: false,
  ),
};

const _adminNavigation = <_PortalNavItem>[
  _PortalNavItem('Dashboard', Icons.dashboard_outlined),
  _PortalNavItem('Employees', Icons.people_outline),
  _PortalNavItem('Leave', Icons.event_note_outlined),
  _PortalNavItem('Field Work', Icons.handyman_outlined),
  _PortalNavItem('Sales', Icons.auto_graph_rounded),
  _PortalNavItem('Communications', Icons.forum_outlined),
  _PortalNavItem('Location Tracking', Icons.location_searching_outlined),
  _PortalNavItem('More', Icons.grid_view_rounded),
  _PortalNavItem('Machines', Icons.print_outlined),
  _PortalNavItem('Attendance approval', Icons.approval_outlined),
];

const _adminMobileNavigation = <_PortalNavItem>[
  _PortalNavItem('Dashboard', Icons.dashboard_outlined),
  _PortalNavItem('Employees', Icons.people_outline),
  _PortalNavItem('Leave', Icons.event_note_outlined),
  _PortalNavItem('Location', Icons.location_searching_outlined),
  _PortalNavItem('More', Icons.grid_view_rounded),
];

const _employeeNavigation = <_PortalNavItem>[
  _PortalNavItem('Home', Icons.home_outlined, Icons.home),
  _PortalNavItem('Attendance', Icons.fact_check_outlined, Icons.fact_check),
  _PortalNavItem('Leave', Icons.event_note_outlined, Icons.event_note),
  _PortalNavItem('My work', Icons.assignment_outlined, Icons.assignment),
  _PortalNavItem('Profile', Icons.person_outline, Icons.person),
];

class _PortalNavItem {
  const _PortalNavItem(this.label, this.icon, [this.selectedIcon]);

  final String label;
  final IconData icon;
  final IconData? selectedIcon;

  NavigationDestination get destination => NavigationDestination(
    icon: Icon(icon),
    selectedIcon: Icon(selectedIcon ?? icon),
    label: label,
  );
}

Future<void> _setPortalTheme(_PortalTheme theme) async {
  _portalTheme.value = theme;
  await _secureStorage.write(key: 'portal_theme', value: theme.name);
  await _secureStorage.write(
    key: 'theme_mode',
    value: _isDarkTheme(theme) ? 'dark' : 'light',
  );
  await _secureStorage.write(
    key: 'echelbee-portal-design',
    value: _isElegantTheme(theme) ? 'elegant' : 'simple',
  );
}

Future<void> _setPortalTextScale(double scale) async {
  final normalized = scale.clamp(1.0, 1.5).toDouble();
  _portalTextScale.value = normalized;
  await _secureStorage.write(
    key: 'portal_text_scale',
    value: normalized.toStringAsFixed(3),
  );
}

bool _isDarkTheme(_PortalTheme theme) =>
    theme == _PortalTheme.elegantDark || theme == _PortalTheme.simpleDark;

bool _isElegantTheme(_PortalTheme theme) =>
    theme == _PortalTheme.elegantLight || theme == _PortalTheme.elegantDark;

Future<void> _togglePortalAppearance() async {
  final current = _portalTheme.value;
  await _setPortalTheme(switch (current) {
    _PortalTheme.elegantLight => _PortalTheme.elegantDark,
    _PortalTheme.elegantDark => _PortalTheme.elegantLight,
    _PortalTheme.simpleLight => _PortalTheme.simpleDark,
    _PortalTheme.simpleDark => _PortalTheme.simpleLight,
  });
}

Future<void> _setPortalDesign(bool elegant) async {
  final dark = _isDarkTheme(_portalTheme.value);
  await _setPortalTheme(
    elegant
        ? (dark ? _PortalTheme.elegantDark : _PortalTheme.elegantLight)
        : (dark ? _PortalTheme.simpleDark : _PortalTheme.simpleLight),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final startup = _initializeFirebase();
  runApp(EchElBeeApp(startup: startup));
}

Future<void> _initializeFirebase() async {
  final startupStartedAt = DateTime.now();
  await Firebase.initializeApp(
    options: kIsWeb ? DefaultFirebaseOptions.web : null,
  );
  if (!kReleaseMode && const bool.fromEnvironment('FSM_TEST_ENV')) {
    final host = kIsWeb ? '127.0.0.1' : '10.0.2.2';
    await FirebaseAuth.instance.useAuthEmulator(host, 9099);
    FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await const MethodChannel('in.echelbee.fsm/counterCapture')
          .invokeMethod('configureTestEnvironment');
    }
  }
  FirebaseAuth.instance.authStateChanges().listen((user) {
    if (user == null) unawaited(clearMilesWebSession());
  });
  final savedTheme = await _secureStorage.read(key: 'portal_theme');
  final savedDesign = await _secureStorage.read(key: 'echelbee-portal-design');
  final legacyTheme = await _secureStorage.read(key: 'theme_mode');
  final savedTextScale = await _secureStorage.read(key: 'portal_text_scale');
  final parsedTextScale = double.tryParse(savedTextScale ?? '');
  _portalTextScale.value = parsedTextScale == null
      ? _defaultPortalTextScale
      : parsedTextScale.clamp(1.0, 1.5).toDouble();
  final wasDark =
      savedTheme == _PortalTheme.elegantDark.name ||
      savedTheme == _PortalTheme.simpleDark.name ||
      savedTheme == 'midnight' ||
      savedTheme == 'fieldCommandDark' ||
      (savedTheme == null && legacyTheme == 'dark');
  final simple =
      savedDesign == 'simple' ||
      savedTheme == _PortalTheme.simpleLight.name ||
      savedTheme == _PortalTheme.simpleDark.name;
  _portalTheme.value = simple
      ? (wasDark ? _PortalTheme.simpleDark : _PortalTheme.simpleLight)
      : (wasDark ? _PortalTheme.elegantDark : _PortalTheme.elegantLight);
  const fullLogoAnimation = Duration(milliseconds: 4600);
  final remainingAnimationTime =
      fullLogoAnimation - DateTime.now().difference(startupStartedAt);
  if (remainingAnimationTime > Duration.zero) {
    await Future<void>.delayed(remainingAnimationTime);
  }
}

class EchElBeeApp extends StatelessWidget {
  const EchElBeeApp({super.key, required this.startup});

  final Future<void> startup;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_PortalTheme>(
      valueListenable: _portalTheme,
      builder: (context, portalTheme, _) => ValueListenableBuilder<double>(
        valueListenable: _portalTextScale,
        builder: (context, textScale, _) => MaterialApp(
          title: 'Ech El Bee FSM',
          debugShowCheckedModeBanner: false,
          theme: _themeFor(portalTheme),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(textScaler: TextScaler.linear(textScale)),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: FutureBuilder<void>(
            future: startup,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const _MessagePage(
                  title: 'Couldn’t connect',
                  message: 'Ech El Bee could not start. Check your internet connection and reopen the app.',
                );
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const _StartupPage();
              }
              return const AuthGate();
            },
          ),
        ),
      ),
    );
  }

  ThemeData _themeFor(_PortalTheme theme) {
    final palette = _portalPalettes[theme]!;
    final isDark = palette.brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: palette.primary,
          brightness: palette.brightness,
        ).copyWith(
          primary: palette.primary,
          onPrimary: palette.onPrimary,
          secondary: palette.secondary,
          onSecondary: palette.onSecondary,
          tertiary: palette.tertiary,
          surface: palette.surface,
          onSurface: palette.onSurface,
          onSurfaceVariant: palette.onSurfaceVariant,
          outline: palette.outline,
          outlineVariant: palette.outline,
          surfaceContainerHighest: palette.surfaceContainer,
          surfaceContainer: palette.surfaceContainer,
        );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: palette.brightness,
      scaffoldBackgroundColor: palette.background,
      fontFamily: 'DmSans',
      textTheme: Typography.material2021(platform: TargetPlatform.android).black
          .apply(
            bodyColor: palette.onSurface,
            displayColor: palette.onSurface,
            fontSizeFactor: 1.04,
          )
          .copyWith(
            displayLarge: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 42,
              height: 1.08,
              color: palette.onSurface,
            ),
            displayMedium: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 36,
              height: 1.12,
              color: palette.onSurface,
            ),
            displaySmall: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 32,
              height: 1.16,
              color: palette.onSurface,
            ),
            headlineLarge: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 30,
              height: 1.16,
              color: palette.onSurface,
            ),
            headlineMedium: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 26,
              height: 1.2,
              color: palette.onSurface,
            ),
            headlineSmall: TextStyle(
              fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
              fontSize: 24,
              height: 1.2,
              color: palette.onSurface,
            ),
          ),
      appBarTheme: AppBarTheme(
        toolbarHeight: palette.isElegant ? 68 : 60,
        backgroundColor: palette.header,
        foregroundColor: palette.headerText,
        iconTheme: IconThemeData(color: palette.headerText),
        actionsIconTheme: IconThemeData(color: palette.headerText),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: palette.headerText,
        ),
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        elevation: isDark ? 0 : (palette.isElegant ? 2 : 1),
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 22 : 12),
          side: BorderSide(color: palette.outline),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.surface,
        indicatorColor: palette.secondary,
        elevation: 0,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected)
                ? palette.primary
                : palette.onSurfaceVariant,
            fontSize: 13,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(color: palette.outline, thickness: 1),
      listTileTheme: ListTileThemeData(
        iconColor: palette.onSurfaceVariant,
        textColor: palette.onSurface,
        titleTextStyle: TextStyle(
          color: palette.onSurface,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
        subtitleTextStyle: TextStyle(
          color: palette.onSurfaceVariant,
          fontSize: 14,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 18 : 11),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.surfaceContainer,
        side: BorderSide(color: palette.outline),
        labelStyle: TextStyle(color: palette.onSurface, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 14 : 9),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surface,
        labelStyle: TextStyle(color: palette.onSurfaceVariant, fontSize: 15),
        hintStyle: TextStyle(color: palette.onSurfaceVariant, fontSize: 15),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 17 : 11),
          borderSide: BorderSide(color: palette.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 17 : 11),
          borderSide: BorderSide(color: palette.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 17 : 11),
          borderSide: BorderSide(color: palette.primary, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.primary,
          foregroundColor: palette.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(palette.isElegant ? 17 : 11),
          ),
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.onSurface,
          side: BorderSide(color: palette.outline),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(palette.isElegant ? 17 : 11),
          ),
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primary,
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(palette.isElegant ? 15 : 10),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: palette.primary,
        foregroundColor: palette.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 20 : 14),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: palette.primary,
        unselectedLabelColor: palette.onSurfaceVariant,
        labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        unselectedLabelStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        indicatorColor: palette.primary,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: palette.surface,
        selectedItemColor: palette.primary,
        unselectedItemColor: palette.onSurfaceVariant,
        selectedLabelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        type: BottomNavigationBarType.fixed,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(palette.isElegant ? 24 : 12),
        ),
      ),
    );
  }
}

class _PortalHeader extends StatelessWidget {
  const _PortalHeader({
    required this.role,
    required this.name,
    required this.onNotifications,
    required this.onSignOut,
    this.pageTitle,
    this.onSettings,
    this.onAssistant,
    this.onWakeWordToggle,
    this.wakeWordEnabled = false,
  });

  final String role;
  final String name;
  final String? pageTitle;
  final VoidCallback onNotifications;
  final VoidCallback onSignOut;
  final VoidCallback? onSettings;
  final VoidCallback? onAssistant;
  final VoidCallback? onWakeWordToggle;
  final bool wakeWordEnabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = _portalPalettes[_portalTheme.value]!;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = screenWidth < 430;
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return Container(
      height: 76,
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
      decoration: BoxDecoration(
        color: palette.header,
        border: Border(bottom: BorderSide(color: palette.outline)),
      ),
      child: Row(
        children: [
          if (screenWidth < 900) ...[
            Container(
              width: compact ? 30 : 34,
              height: compact ? 30 : 34,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Text(
                'EB',
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pageTitle ?? 'Ech El Bee',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: palette.headerText,
                  fontFamily: palette.isElegant ? 'InstrumentSerif' : 'DmSans',
                  fontSize: palette.isElegant ? 19 : 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (!compact)
                Text(
                  pageTitle == null ? role : _friendlyDate(DateTime.now()),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.headerText.withValues(alpha: .72),
                  ),
                ),
            ],
          ),
          const Spacer(),
          _DesignDirectionSwitcher(
            palette: palette,
            compact: screenWidth < 700,
          ),
          PopupMenuButton<double>(
            tooltip: 'Text size · ${(_portalTextScale.value * 100).round()}%',
            onSelected: (value) => unawaited(_setPortalTextScale(value)),
            itemBuilder: (context) {
              final options = <double>{
                for (var percent = 100; percent <= 150; percent += 5)
                  percent / 100,
                _defaultPortalTextScale,
              }.toList()..sort();
              return options
                  .map(
                    (value) => PopupMenuItem<double>(
                      value: value,
                      child: Text('${(value * 100).round()}%'),
                    ),
                  )
                  .toList(growable: false);
            },
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.text_fields_rounded, color: palette.headerText),
                  if (!compact) ...[
                    const SizedBox(width: 3),
                    Text(
                      '${(_portalTextScale.value * 100).round()}%',
                      style: TextStyle(
                        color: palette.headerText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (onAssistant != null)
            IconButton(
              tooltip: wakeWordEnabled
                  ? 'Turn voice mic off'
                  : 'Turn voice mic on',
              onPressed: onWakeWordToggle,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                wakeWordEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
                color: wakeWordEnabled ? scheme.primary : palette.headerText,
              ),
            ),
          if (onAssistant != null)
            IconButton(
              tooltip: 'Open voice assistant',
              onPressed: onAssistant,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: compact ? 38 : 44,
                height: compact ? 38 : 44,
              ),
              icon: Icon(Icons.mic_none_rounded, color: palette.headerText),
            ),
          IconButton(
            tooltip: _isDarkTheme(_portalTheme.value)
                ? 'Switch to light mode'
                : 'Switch to dark mode',
            onPressed: _togglePortalAppearance,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: compact ? 38 : 44,
              height: compact ? 38 : 44,
            ),
            icon: Icon(
              _isDarkTheme(_portalTheme.value)
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              color: palette.headerText,
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: onNotifications,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: compact ? 38 : 44,
              height: compact ? 38 : 44,
            ),
            icon: Icon(
              Icons.notifications_none_rounded,
              color: palette.headerText,
            ),
          ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            IconButton(
              tooltip: 'Check for app updates',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AppUpdatesPage()),
              ),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: compact ? 38 : 44,
                height: compact ? 38 : 44,
              ),
              icon: Icon(
                Icons.system_update_outlined,
                color: palette.headerText,
              ),
            ),
          if (onSettings != null)
            IconButton(
              tooltip: 'Settings',
              onPressed: onSettings,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: compact ? 38 : 44,
                height: compact ? 38 : 44,
              ),
              icon: Icon(Icons.settings_outlined, color: palette.headerText),
            ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            IconButton(
              tooltip: 'Sign out',
              onPressed: onSignOut,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: compact ? 38 : 44,
                height: compact ? 38 : 44,
              ),
              icon: Icon(Icons.logout_rounded, color: palette.headerText),
            )
          else
            PopupMenuButton<String>(
              tooltip: name,
              padding: EdgeInsets.zero,
              constraints: BoxConstraints.tightFor(
                width: compact ? 40 : 44,
                height: compact ? 40 : 44,
              ),
              onSelected: (value) {
                if (value == 'signout') onSignOut();
                if (value == 'settings') onSettings?.call();
              },
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  enabled: false,
                  value: 'profile',
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'signout',
                  child: Text('Sign out'),
                ),
              ],
              child: Padding(
                padding: EdgeInsets.only(left: compact ? 2 : 6),
                child: CircleAvatar(
                  radius: compact ? 16 : 18,
                  backgroundColor: scheme.secondary,
                  foregroundColor: scheme.onSecondary,
                  child: Text(
                    initials.isEmpty ? 'EB' : initials,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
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

class _DesignDirectionSwitcher extends StatelessWidget {
  const _DesignDirectionSwitcher({required this.palette, this.compact = false});

  final _PortalThemePalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final selectedElegant = palette.isElegant;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surfaceContainer,
        border: Border.all(color: palette.outline),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DirectionChoice(
            label: 'Elegant',
            icon: Icons.auto_awesome_outlined,
            compact: compact,
            selected: selectedElegant,
            palette: palette,
            onTap: () => _setPortalDesign(true),
          ),
          _DirectionChoice(
            label: 'Simple',
            icon: Icons.view_agenda_outlined,
            compact: compact,
            selected: !selectedElegant,
            palette: palette,
            onTap: () => _setPortalDesign(false),
          ),
        ],
      ),
    );
  }
}

class _DirectionChoice extends StatelessWidget {
  const _DirectionChoice({
    required this.label,
    required this.icon,
    required this.compact,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool compact;
  final bool selected;
  final _PortalThemePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? palette.surface : Colors.transparent,
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      excludeFromSemantics: false,
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Tooltip(
        message: label,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 9 : 12,
            vertical: compact ? 8 : 7,
          ),
          child: compact
              ? Icon(
                  icon,
                  size: 16,
                  semanticLabel: label,
                  color: selected ? palette.primary : palette.onSurfaceVariant,
                )
              : Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? palette.onSurface
                        : palette.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
        ),
      ),
    ),
  );
}

class _PortalSidebar extends StatelessWidget {
  const _PortalSidebar({
    required this.role,
    required this.displayName,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelect,
  });

  final String role;
  final String displayName;
  final List<_PortalNavItem> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = _portalPalettes[_portalTheme.value]!;
    return Container(
      width: 256,
      color: palette.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: palette.primary,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'EB',
                    style: TextStyle(
                      color: palette.onPrimary,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ech El Bee',
                        style: TextStyle(
                          color: palette.sidebarText,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        role,
                        style: TextStyle(
                          color: palette.sidebarText.withValues(alpha: .7),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(
              'WORKSPACE',
              style: TextStyle(
                color: palette.sidebarText.withValues(alpha: .6),
                fontSize: 10,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (var index = 0; index < destinations.length; index++)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: Material(
                      color: index == selectedIndex
                          ? palette.sidebarSelected
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onSelect(index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                index == selectedIndex
                                    ? destinations[index].selectedIcon ??
                                          destinations[index].icon
                                    : destinations[index].icon,
                                size: 19,
                                color: index == selectedIndex
                                    ? palette.sidebarSelectedText
                                    : palette.sidebarText,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                destinations[index].label,
                                style: TextStyle(
                                  color: index == selectedIndex
                                      ? palette.sidebarSelectedText
                                      : palette.sidebarText,
                                  fontWeight: index == selectedIndex
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            child: Text(
              '$displayName · $role',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.sidebarText.withValues(alpha: .62),
                fontSize: 10,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PortalTopNavigation extends StatelessWidget {
  const _PortalTopNavigation({
    required this.destinations,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<_PortalNavItem> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = _portalPalettes[_portalTheme.value]!;
    return Container(
      height: 62,
      decoration: BoxDecoration(
        color: palette.header,
        border: Border(bottom: BorderSide(color: palette.outline)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const SizedBox(width: 14),
            for (var index = 0; index < destinations.length; index++)
              InkWell(
                onTap: () => onSelect(index),
                child: Container(
                  height: 62,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: index == selectedIndex
                            ? palette.primary
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        index == selectedIndex
                            ? destinations[index].selectedIcon ??
                                  destinations[index].icon
                            : destinations[index].icon,
                        size: 18,
                        color: index == selectedIndex
                            ? palette.primary
                            : palette.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        destinations[index].label,
                        style: TextStyle(
                          color: index == selectedIndex
                              ? palette.primary
                              : palette.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: index == selectedIndex
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }
}

class _StartupPage extends StatelessWidget {
  const _StartupPage();

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Padding(
        padding: EdgeInsets.all(36),
        child: Image(
          image: AssetImage('assets/echelbee_logo_animated.gif'),
          height: 240,
          fit: BoxFit.contain,
        ),
      ),
    ),
  );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.userChanges(),
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting &&
            !authSnapshot.hasData) {
          return const _LoadingPage();
        }
        final user = authSnapshot.data;
        if (user == null) return const AuthPage();

        return StreamBuilder<Map<String, dynamic>?>(
          stream: const PrimaryDataStore().watchOwnProfile(),
          builder: (context, profileSnapshot) {
            if (profileSnapshot.connectionState == ConnectionState.waiting &&
                !profileSnapshot.hasData) {
              return const _LoadingPage();
            }
            if (profileSnapshot.hasError) {
              return _MessagePage(
                title: 'Can’t load your profile',
                message: 'Check your connection and try again. Your account data stays protected.',
                actionLabel: 'Sign out',
                onAction: () => FirebaseAuth.instance.signOut(),
              );
            }
            final profileValue = profileSnapshot.data?['data'];
            final profile = profileValue is Map
                ? Map<String, dynamic>.from(profileValue)
                : null;
            if (profile == null) {
              return _MessagePage(
                title: 'Registration is still syncing',
                message: 'Your sign-in was created, but the employee profile has not arrived yet.',
                actionLabel: 'Refresh',
                onAction: () => user.reload(),
                secondaryLabel: 'Sign out',
                onSecondary: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (profile['role'] == 'employee' &&
                employeeExitDate(profile) != null &&
                employeeAccessHasExpired(profile, DateTime.now())) {
              return _MessagePage(
                title: 'Employment access period ended',
                message: 'Your four-day exit access has ended. Contact the administrator if you need help.',
                actionLabel: 'Sign out',
                onAction: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (profile['accountStatus'] != 'active') {
              return _MessagePage(
                title: 'Account unavailable',
                message: 'Your account is not active. Contact your administrator for help.',
                actionLabel: 'Sign out',
                onAction: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (kIsWeb &&
                profile['role'] != 'admin' &&
                profile['webAccessEnabled'] != true) {
              return _MessagePage(
                title: 'Use the employee application',
                message: 'Employee accounts can sign in through the mobile application. Web portal access is reserved for administrators.',
                actionLabel: 'Sign out',
                onAction: () => FirebaseAuth.instance.signOut(),
              );
            }
            return SignedInPortal(
              key: ValueKey(user.uid),
              user: user,
              profile: profile,
            );
          },
        );
      },
    );
  }
}

String _authEmailForUsername(String username) =>
    username == 'echelbee' ? _supportEmail : '$username@users.echelbee.invalid';

class SignedInPortal extends StatefulWidget {
  const SignedInPortal({super.key, required this.user, required this.profile});

  final User user;
  final Map<String, dynamic> profile;

  @override
  State<SignedInPortal> createState() => _SignedInPortalState();
}

class _SignedInPortalState extends State<SignedInPortal> {
  Timer? _employmentTimer;

  @override
  void initState() {
    super.initState();
    _scheduleEmploymentBoundary();
  }

  @override
  void didUpdateWidget(covariant SignedInPortal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile['exitDateAt'] != widget.profile['exitDateAt'] ||
        oldWidget.profile['exitDate'] != widget.profile['exitDate'] ||
        oldWidget.profile['exitAccessUntil'] !=
            widget.profile['exitAccessUntil'] ||
        oldWidget.profile['role'] != widget.profile['role']) {
      _scheduleEmploymentBoundary();
    }
  }

  void _scheduleEmploymentBoundary() {
    _employmentTimer?.cancel();
    if (widget.profile['role'] != 'employee') return;
    final exitDate = employeeExitDate(widget.profile);
    if (exitDate == null) return;
    final now = DateTime.now();
    final exitBoundary = employeeExitDateBoundary(exitDate).toDate();
    final accessDeadline = employeeExitAccessUntil(widget.profile);
    final nextBoundary = now.isBefore(exitBoundary)
        ? exitBoundary
        : accessDeadline != null && now.isBefore(accessDeadline)
        ? accessDeadline
        : null;
    if (nextBoundary == null) return;
    _employmentTimer = Timer(
      nextBoundary.difference(now) + const Duration(seconds: 1),
      () {
        if (!mounted) return;
        setState(() {});
        _scheduleEmploymentBoundary();
      },
    );
  }

  @override
  void dispose() {
    _employmentTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.profile['role'] == 'admin') {
      return AdminShell(user: widget.user, profile: widget.profile);
    }
    final now = DateTime.now();
    if (employeeAccessHasExpired(widget.profile, now)) {
      return _MessagePage(
        title: 'Employment access period ended',
        message: 'Your four-day exit access has ended. Contact Admin if you need help.',
        actionLabel: 'Sign out',
        onAction: () => FirebaseAuth.instance.signOut(),
      );
    }
    if (employeeExitGraceIsActive(widget.profile, now)) {
      return EmployeeExitPortal(
        userId: widget.user.uid,
        profile: widget.profile,
        onSignOut: () => FirebaseAuth.instance.signOut(),
      );
    }
    return AppShell(user: widget.user, profile: widget.profile);
  }
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.user, required this.profile});

  final User user;
  final Map<String, dynamic> profile;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> with WidgetsBindingObserver {
  int _index = 0;
  String _adminShiftSessionId = '';
  String? _adminShiftDeviceId;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _adminShiftSessionSubscription;
  Timer? _adminShiftHeartbeat;
  bool _adminShiftReady = false;
  bool _adminShiftClaiming = false;
  bool _voiceWakeEnabled = false;
  bool _voiceAssistantOpen = false;
  final _employeeAttendanceKey = GlobalKey<_AdminEmployeeAttendancePageState>();
  Timer? _trashPurgeTimer;
  Timer? _monthlyPayrollTimer;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _machineIndexSubscription;
  final _machineIndexInFlight = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        voice.autoStartWakeWord(_onVoiceWakeWord, _showVoiceWakeError, (
          enabled,
        ) {
          if (mounted) setState(() => _voiceWakeEnabled = enabled);
        });
      });
    }
    if (_canAdminUseLocation) unawaited(_initializeAdminShift());
    final notificationLink = kIsWeb
        ? Uri.base.queryParameters['notification']
        : null;
    if (notificationLink != null) {
      final id = notificationLink;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => NotificationDeliveryPage(notificationId: id),
            ),
          );
      });
    }
    _reconcileExitedEmployees();
    _backfillTrashFlags();
    _machineIndexSubscription = FirebaseFirestore.instance
        .collection('serviceCalls')
        .snapshots()
        .listen(_indexMachines, onError: (Object _) {});
    _purgeTrash();
    _monthlyPayrollTimer = Timer.periodic(const Duration(minutes: 15), (_) {
      _reconcileExitedEmployees();
    });
    _trashPurgeTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => _purgeTrash(),
    );
  }

  bool get _canAdminUseLocation =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      '${widget.profile['username'] ?? ''}'.trim().toLowerCase() != 'echelbee';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _adminShiftReady) {
      unawaited(_heartbeatAdminShift());
      unawaited(_resumeAdminShiftMonitoring());
    }
  }

  Future<void> _initializeAdminShift() async {
    if (_adminShiftClaiming || _adminShiftReady || !_canAdminUseLocation)
      return;
    _adminShiftClaiming = true;
    try {
      final uid = widget.user.uid;
      final native = const MethodChannel('in.echelbee.fsm/monitoring');
      final device = await native.invokeMapMethod<String, dynamic>(
        'getStableDeviceProfile',
        {'uid': uid},
      );
      final hardwareId = device?['deviceId'] as String?;
      final deviceKey = 'registered_employee_device_${widget.user.uid}';
      var deviceId = await _secureStorage.read(key: deviceKey);
      if (deviceId == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(deviceId)) {
        deviceId =
            hardwareId != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(hardwareId)
            ? hardwareId
            : _createSessionId();
        await _secureStorage.write(key: deviceKey, value: deviceId);
      }
      final proofKey = 'employee_installation_proof_$uid';
      var proof = await _secureStorage.read(key: proofKey);
      if (proof == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(proof)) {
        proof = _createSessionId();
        await _secureStorage.write(key: proofKey, value: proof);
      }
      final result = await callFsmBackend('claimEmployeeDevice', {
        'deviceId': deviceId,
        'hardwareDeviceId': deviceId,
        'proof': proof,
        'deviceLabel': (device?['deviceLabel'] as String? ?? 'Android device')
            .characters
            .take(100)
            .toString(),
        'appVersion': _employeeAppVersion,
        'platform': 'android',
      });
      final token = result['token'] as String?;
      if (token != null)
        await FirebaseAuth.instance.signInWithCustomToken(token);
      if (!mounted) return;
      _adminShiftDeviceId = deviceId;
      _adminShiftSessionId = result['sessionId'] as String;
      final reference = FirebaseFirestore.instance
          .collection('activeEmployeeSessions')
          .doc(uid);
      _adminShiftSessionSubscription = reference.snapshots().listen((snapshot) {
        if (!mounted || snapshot.metadata.isFromCache) return;
        if (!snapshot.exists ||
            snapshot.data()?['sessionId'] != _adminShiftSessionId) {
          unawaited(_endAdminShiftSession(stopMonitoring: true));
        }
      });
      setState(() => _adminShiftReady = true);
      _adminShiftHeartbeat = Timer.periodic(
        const Duration(minutes: 10),
        (_) => unawaited(_heartbeatAdminShift()),
      );
      await _resumeAdminShiftMonitoring();
    } catch (_) {
      if (mounted)
        setState(() {
          _adminShiftReady = false;
          _adminShiftClaiming = false;
        });
      if (mounted) {
        Future<void>.delayed(const Duration(seconds: 20), () {
          if (mounted && !_adminShiftReady) unawaited(_initializeAdminShift());
        });
      }
    } finally {
      _adminShiftClaiming = false;
    }
  }

  void _onVoiceWakeWord() {
    unawaited(_openVoiceAssistant(fromWakeWord: true));
  }

  void _showVoiceWakeError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _setVoiceWakeEnabled(bool enabled) {
    if (!kIsWeb) return;
    if (!enabled) {
      voice.disableWakeWord();
      if (mounted) setState(() => _voiceWakeEnabled = false);
      return;
    }
    voice.enableWakeWord(_onVoiceWakeWord, _showVoiceWakeError, (value) {
      if (mounted) setState(() => _voiceWakeEnabled = value);
    });
  }

  Future<void> _openVoiceAssistant({bool fromWakeWord = false}) async {
    if (_voiceAssistantOpen || !mounted) return;
    _voiceAssistantOpen = true;
    voice.pauseWakeWord();
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => AdminVoiceAssistantDialog(
          initialPrompt: fromWakeWord
              ? 'Yes, what task should I help with?'
              : null,
          autoListen: !fromWakeWord,
          wakeWordEnabled: _voiceWakeEnabled,
          onWakeWordChanged: _setVoiceWakeEnabled,
        ),
      );
    } finally {
      _voiceAssistantOpen = false;
      if (mounted && _voiceWakeEnabled) _setVoiceWakeEnabled(true);
    }
  }

  Future<void> _heartbeatAdminShift() async {
    if (!_adminShiftReady || _adminShiftDeviceId == null) return;
    final reference = FirebaseFirestore.instance
        .collection('activeEmployeeSessions')
        .doc(widget.user.uid);
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(reference);
        if (!snapshot.exists ||
            snapshot.data()?['sessionId'] != _adminShiftSessionId ||
            snapshot.data()?['deviceId'] != _adminShiftDeviceId) {
          throw StateError('Admin device session ended.');
        }
        transaction.update(reference, {
          'lastActivityAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } on FirebaseException {
      /* Firestore retries when connectivity returns. */
    } on StateError {
      await _endAdminShiftSession(stopMonitoring: true);
      if (mounted) await FirebaseAuth.instance.signOut();
    }
  }

  Future<void> _resumeAdminShiftMonitoring() async {
    if (!_adminShiftReady || _adminShiftSessionId.isEmpty) return;
    final day = indiaBusinessDateKey(DateTime.now());
    try {
      final docs = await Future.wait([
        FirebaseFirestore.instance
            .collection('attendance')
            .doc('${widget.user.uid}_${day}_in')
            .get(),
        FirebaseFirestore.instance
            .collection('attendance')
            .doc('${widget.user.uid}_${day}_out')
            .get(),
      ]);
      final checkedIn = docs[0].exists && docs[0].data()?['voided'] != true;
      final checkedOut = docs[1].exists && docs[1].data()?['voided'] != true;
      if (checkedIn && !checkedOut) {
        await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMethod<bool>('startWorkMonitoring', {
              'uid': widget.user.uid,
              'employeeName': widget.profile['fullName'] ?? 'Administrator',
              'sessionId': _adminShiftSessionId,
              'punchInitiated': true,
              'monitorCalls': false,
            });
      }
    } catch (_) {
      /* A missing shift or unavailable network never starts monitoring. */
    }
  }

  Future<void> _endAdminShiftSession({bool stopMonitoring = false}) async {
    _adminShiftHeartbeat?.cancel();
    await _adminShiftSessionSubscription?.cancel();
    if (stopMonitoring && _canAdminUseLocation) {
      try {
        await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMethod<bool>('stopLocation');
        await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMethod<bool>('stopCallMonitoring');
      } catch (_) {
        /* Session revocation is still handled by the server. */
      }
    }
    if (_adminShiftSessionId.isNotEmpty) {
      try {
        await callFsmBackend('endEmployeeDevices', {'uid': widget.user.uid});
      } catch (_) {
        /* The next authenticated login can reclaim this account. */
      }
    }
    _adminShiftSessionId = '';
    _adminShiftReady = false;
  }

  Future<void> _adminSignOut() async {
    await _endAdminShiftSession(stopMonitoring: true);
    await clearMilesWebSession();
    await FirebaseAuth.instance.signOut();
  }

  void _indexMachines(QuerySnapshot<Map<String, dynamic>> snapshot) {
    for (final doc in snapshot.docs) {
      final job = doc.data();
      if (job['isDeleted'] == true) continue;
      final identity = machineIdentity(job);
      if (identity['customerName'] == '') continue;
      final needsCustomer = (job['customerId'] as String? ?? '').isEmpty;
      final hasMachineIdentity =
          identity['machineModel'] != '' ||
          identity['machineSerialNumber'] != '' ||
          (job['machineId'] as String? ?? '').isNotEmpty;
      final needsMachine =
          hasMachineIdentity &&
          (job['machineRegistrySynced'] != true ||
              (job['status'] == 'completed' &&
                  job['reportData'] is Map &&
                  job['machineHistoryIndexed'] != true));
      if ((!needsCustomer && !needsMachine) ||
          !_machineIndexInFlight.add(doc.id)) {
        continue;
      }
      unawaited(_indexMachine(doc));
    }
  }

  Future<void> _indexMachine(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    try {
      await indexWorkOrderMachine(
        jobRef: doc.reference,
        job: doc.data(),
        administratorUid: widget.user.uid,
      );
    } catch (_) {
      // Retry pending indexing when the next work order snapshot arrives.
    } finally {
      _machineIndexInFlight.remove(doc.id);
    }
  }

  Future<void> _purgeTrash() async {
    try {
      await TrashArchiveService.purgeExpired();
    } on FirebaseException {
      // Expired records remain in Trash if cleanup is temporarily unavailable.
    }
  }

  Future<void> _backfillTrashFlags() async {
    final db = FirebaseFirestore.instance;
    for (final collection in const ['serviceCalls', 'holidays']) {
      try {
        final snapshot = await db.collection(collection).get();
        final repairs =
            <(DocumentReference<Map<String, dynamic>>, Map<String, dynamic>)>[];
        for (final doc in snapshot.docs) {
          final data = doc.data();
          if (data['isDeleted'] == true) continue;
          final changes = <String, dynamic>{};
          if (!data.containsKey('isDeleted')) changes['isDeleted'] = false;
          if (collection == 'serviceCalls') {
            final assigned = engineeringAssignees(data);
            final old = data['assignedEngineerUids'];
            if (assigned.isNotEmpty &&
                (old is! List ||
                    old.length != assigned.length ||
                    !assigned.every(old.contains))) {
              changes['assignedEngineerUids'] = assigned.toList();
            }
            if (assigned.isNotEmpty &&
                (data['status'] == null || data['status'] == 'unassigned')) {
              changes['status'] = 'assigned';
            }
          }
          if (changes.isNotEmpty) repairs.add((doc.reference, changes));
        }
        for (var start = 0; start < repairs.length; start += 400) {
          final batch = db.batch();
          for (final (ref, changes) in repairs.skip(start).take(400)) {
            batch.update(ref, changes);
          }
          await batch.commit();
        }
      } on FirebaseException {
        // Existing records remain visible to Admin; the employee query is retried next session.
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _adminShiftHeartbeat?.cancel();
    unawaited(_adminShiftSessionSubscription?.cancel());
    _trashPurgeTimer?.cancel();
    _monthlyPayrollTimer?.cancel();
    unawaited(_machineIndexSubscription?.cancel());
    super.dispose();
  }

  Future<void> _reconcileExitedEmployees() async {
    try {
      final employees = await FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'employee')
          .get();
      final batch = FirebaseFirestore.instance.batch();
      var pendingUpdates = 0;
      final ordered = [...employees.docs]..sort((a, b) => a.id.compareTo(b.id));
      final seenCodes = <String>{};
      final occupiedCodes = employees.docs
          .map(
            (doc) => '${doc.data()['employeeId'] ?? ''}'.trim().toUpperCase(),
          )
          .where((code) => code.isNotEmpty)
          .toSet();
      for (final employee in ordered) {
        final profile = employee.data();
        final changes = <String, dynamic>{};
        if (profile['isDeleted'] == true) continue;
        final code = '${profile['employeeId'] ?? ''}'.trim().toUpperCase();
        if (code.isEmpty || !seenCodes.add(code)) {
          var replacement = _employeeCode('', employee.id);
          for (var suffix = 1; occupiedCodes.contains(replacement); suffix++) {
            replacement = '${_employeeCode('', employee.id)}-$suffix';
          }
          changes['employeeId'] = replacement;
          occupiedCodes.add(replacement);
        }
        final joining = employeeJoiningDate(profile);
        if (profile['dateOfJoining'] == null && joining != null) {
          changes['dateOfJoining'] = employeeDateKey(joining);
        }
        if (profile['employmentStartDate'] == null && joining != null) {
          changes['employmentStartDate'] = employeeDateKey(joining);
        }
        final exit = employeeExitDate(profile);
        if (exit != null &&
            profile['exitAccessUntil'] != employeeExitAccessBoundary(exit)) {
          changes['exitDateAt'] = employeeExitDateBoundary(exit);
          changes['exitAccessUntil'] = employeeExitAccessBoundary(exit);
        }
        if (exit != null &&
            profile['accountStatus'] == 'active' &&
            employeeAccessHasExpired(profile, DateTime.now())) {
          changes.addAll({
            'accountStatus': 'disabled',
            'disabledReason': 'exit_period_ended',
            'disabledAt': FieldValue.serverTimestamp(),
          });
        }
        if (changes.isNotEmpty) {
          changes['updatedAt'] = FieldValue.serverTimestamp();
          batch.update(employee.reference, changes);
          pendingUpdates++;
        }
      }
      if (pendingUpdates > 0) await batch.commit();
    } on FirebaseException {
      // Rules already stop employee access at the deadline; this sync updates Admin's status list.
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      AdminOverviewPage(
        administratorName: widget.profile['fullName'] as String? ?? 'Admin',
        onOpenTab: (index) => setState(() => _index = index),
        onOpenAttendance: () {
          _employeeAttendanceKey.currentState?.selectTab(1);
          setState(() => _index = 1);
        },
        onOpenNotifications: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                NotificationsPage(userId: widget.user.uid, administrator: true),
          ),
        ),
        onOpenFieldOperations: (filter) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AdminFieldOperationsPage(
              administratorUid: widget.user.uid,
              initialFilter: filter,
            ),
          ),
        ),
        onOpenSalesCenter: () => setState(() => _index = 4),
      ),
      AdminEmployeeAttendancePage(
        key: _employeeAttendanceKey,
        currentUid: widget.user.uid,
      ),
      LeaveApprovalsPage(administratorUid: widget.user.uid),
      AdminFieldOperationsPage(administratorUid: widget.user.uid),
      AdminSalesCenterPage(
        administratorUid: widget.user.uid,
        onReturnToPortal: () => setState(() => _index = 0),
      ),
      AdminCommunicationsPage(administratorUid: widget.user.uid),
      AdminLocationTrackingPage(administratorUid: widget.user.uid),
      AdminMorePage(
        administratorUid: widget.user.uid,
        onOpenSalesCenter: () => setState(() => _index = 4),
        onOpenCommunications: () => setState(() => _index = 5),
        onOpenFieldOperations: (filter) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AdminFieldOperationsPage(
              administratorUid: widget.user.uid,
              initialFilter: filter,
            ),
          ),
        ),
      ),
      const MachineLifecyclePage(),
      const AttendanceWorkflowPage(administrator: true),
    ];
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final elegant = _isElegantTheme(_portalTheme.value);
            return Row(
              children: [
                if (wide && elegant)
                  _PortalSidebar(
                    role: 'Admin portal',
                    displayName:
                        widget.profile['fullName'] as String? ?? 'Admin',
                    destinations: _adminNavigation,
                    selectedIndex: _index,
                    onSelect: (value) => setState(() => _index = value),
                  ),
                Expanded(
                  child: Column(
                    children: [
                      _PortalHeader(
                        role: 'Admin portal',
                        name: widget.profile['fullName'] as String? ?? 'Admin',
                        pageTitle: _adminNavigation[_index].label,
                        onNotifications: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => NotificationsPage(
                              userId: widget.user.uid,
                              administrator: true,
                            ),
                          ),
                        ),
                        onSettings: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AdminSettingsPage(
                              administratorUid: widget.user.uid,
                            ),
                          ),
                        ),
                        onSignOut: _adminSignOut,
                        onAssistant: kIsWeb
                            ? () => unawaited(_openVoiceAssistant())
                            : null,
                        onWakeWordToggle: kIsWeb
                            ? () => _setVoiceWakeEnabled(!_voiceWakeEnabled)
                            : null,
                        wakeWordEnabled: _voiceWakeEnabled,
                      ),
                      if (_canAdminUseLocation && _index == 0)
                        _AdminSelfAttendancePanel(
                          user: widget.user,
                          profile: widget.profile,
                          sessionId: _adminShiftSessionId,
                          sessionReady: _adminShiftReady,
                          sessionClaiming: _adminShiftClaiming,
                          onRetry: () => unawaited(_initializeAdminShift()),
                        ),
                      if (wide && !elegant)
                        _PortalTopNavigation(
                          destinations: _adminNavigation,
                          selectedIndex: _index,
                          onSelect: (value) => setState(() => _index = value),
                        ),
                      Expanded(
                        child: IndexedStack(
                          index: _index,
                          children: [
                            for (final (index, page) in pages.indexed)
                              HeroMode(enabled: index == _index, child: page),
                          ],
                        ),
                      ),
                      if (!wide)
                        NavigationBar(
                          selectedIndex: _index >= 3
                              ? (_index == 6 ? 3 : 4)
                              : _index,
                          onDestinationSelected: (value) => setState(
                            () => _index = switch (value) {
                              3 => 6,
                              4 => 7,
                              _ => value,
                            },
                          ),
                          destinations: _adminMobileNavigation
                              .map((item) => item.destination)
                              .toList(),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AdminUserRecord {
  const _AdminUserRecord({
    required this.id,
    required this.value,
    required this.revision,
  });

  factory _AdminUserRecord.fromPrimaryRow(Map<String, dynamic> row) =>
      _AdminUserRecord(
        id: row['id'] as String? ?? '',
        value: Map<String, dynamic>.from((row['data'] as Map?) ?? const {}),
        revision: (row['revision'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final Map<String, dynamic> value;
  final int revision;

  Map<String, dynamic> data() => value;

  DocumentReference<Map<String, dynamic>> get reference =>
      FirebaseFirestore.instance.collection('users').doc(id);
}

Stream<List<_AdminUserRecord>> _watchAdminUserRecords() async* {
  while (true) {
    try {
      yield await _loadPrimaryUserRecords();
    } catch (error) {
      try {
        // Firestore is still maintained as a read mirror during the cutover.
        // Keep the employee list available during a temporary API outage.
        final snapshot = await FirebaseFirestore.instance
            .collection('users')
            .get()
            .timeout(const Duration(seconds: 15));
        yield snapshot.docs
            .map(
              (doc) => _AdminUserRecord(
                id: doc.id,
                value: doc.data(),
                revision: (doc.data()['revision'] as num?)?.toInt() ?? 0,
              ),
            )
            .toList(growable: false);
      } catch (fallbackError, fallbackStackTrace) {
        debugPrint(
          'Employee account stores unavailable: $error; $fallbackError',
        );
        yield* Stream<List<_AdminUserRecord>>.error(
          fallbackError,
          fallbackStackTrace,
        );
      }
    }
    await Future<void>.delayed(const Duration(seconds: 15));
  }
}

Future<List<_AdminUserRecord>> _loadPrimaryUserRecords() async {
  final rows = <Map<String, dynamic>>[];
  var offset = 0;
  while (true) {
    final page = await const PrimaryDataStore().query(
      collectionPath: 'users',
      limit: 500,
      offset: offset,
    );
    rows.addAll(page);
    if (page.length < 500) break;
    offset += page.length;
  }
  return rows
      .map(_AdminUserRecord.fromPrimaryRow)
      .where((record) => record.id.isNotEmpty)
      .toList(growable: false);
}

class AdminUsersPage extends StatelessWidget {
  const AdminUsersPage({super.key, required this.currentUid});

  final String currentUid;

  Future<void> _requestEmployeeLocation(
    BuildContext context,
    String employeeUid,
  ) async {
    try {
      final employee = await const PrimaryDataStore()
          .getDocument('users/$employeeUid')
          .timeout(const Duration(seconds: 12));
      final profile = employee['data'] as Map<String, dynamic>? ?? const {};
      if (!['employee', 'admin'].contains(profile['role']) ||
          '${profile['username'] ?? ''}'.trim().toLowerCase() == 'echelbee' ||
          profile['accountStatus'] != 'active') {
        throw StateError(
          'This account is not eligible for work location tracking.',
        );
      }
      final receipt = await requestEmployeeLocationFix(
        firestore: FirebaseFirestore.instance,
        employeeUid: employeeUid,
        administratorUid: currentUid,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Location request ${receipt.attempt} saved. Waiting for the phone to respond.',
            ),
          ),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${error.message}')));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Requesting location')),
          ),
        );
      }
    } on TimeoutException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Location request timed out while contacting the server. Check the connection and retry.',
            ),
          ),
        );
      }
    } catch (error, stackTrace) {
      debugPrint('Admin location request failed: $error\n$stackTrace');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Location request failed (${error.runtimeType}). Refresh the employee list and retry.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _createAccount(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _CreateAccountDialog(createdByUid: currentUid),
    );
  }

  Future<void> _signOutEmployeeEverywhere(
    BuildContext context,
    _AdminUserRecord employee,
  ) async {
    final data = employee.data();
    if (!['employee', 'admin'].contains(data['role']) ||
        '${data['username'] ?? ''}'.trim().toLowerCase() == 'echelbee' ||
        employee.id == currentUid) {
      return;
    }
    final name = data['fullName'] as String? ?? 'this account';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out from all devices?'),
        content: Text(
          '$name will be signed out from registered app sessions. Their account and work records will remain unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.logout),
            label: const Text('Sign out everywhere'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await callFsmBackend('endEmployeeDevices', {'uid': employee.id});
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('All sessions for $name have ended.')),
      );
    } on FirebaseException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            firestoreActionError(error, 'Signing out the employee'),
          ),
        ),
      );
    }
  }

  Future<void> _moveEmployeeToTrash(
    BuildContext context,
    _AdminUserRecord doc,
  ) async {
    final data = doc.data();
    if (doc.id == currentUid || data['role'] != 'employee') return;
    final name = data['fullName'] as String? ?? 'This employee';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move employee to Trash?'),
        content: Text(
          '$name will be disabled and removed from active employee lists. You can restore the account for 60 days. Attendance and payroll history are kept in the Admin portal.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'users',
        sourceId: doc.id,
        itemType: 'employee',
        displayName: name,
        displayDetails:
            '@${data['username'] ?? '—'} · ${data['employeeId'] ?? 'No employee ID'}',
        administratorUid: currentUid,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Employee moved to Trash and disabled.'),
          ),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${error.message}')));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not move this employee to Trash: ${error.message ?? error.code}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _changeStatus(BuildContext context, _AdminUserRecord doc) async {
    if (doc.id == currentUid) return;
    final data = doc.data();
    final next = data['accountStatus'] == 'active' ? 'disabled' : 'active';
    try {
      final username = '${data['username'] ?? ''}'.trim().toLowerCase();
      final authEmail =
          data['authLoginEmail'] as String? ?? _authEmailForUsername(username);
      final directoryRef = FirebaseFirestore.instance
          .collection('loginDirectory')
          .doc(username);
      final batch = FirebaseFirestore.instance.batch();
      batch.update(doc.reference, {
        'accountStatus': next,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (next == 'active') {
        batch.set(directoryRef, {
          'uid': doc.id,
          'authEmail': authEmail,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        batch.delete(directoryRef);
      }
      await batch.commit();
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Updating this account')),
          ),
        );
      }
    }
  }

  Future<void> _changeRole(
    BuildContext context,
    _AdminUserRecord doc,
    String role,
  ) async {
    if (doc.id == currentUid) return;
    try {
      await doc.reference.update({
        'role': role,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Updating this account')),
          ),
        );
      }
    }
  }

  Future<void> _editAccount(BuildContext context, _AdminUserRecord doc) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _EditAccountDialog(document: doc),
    );
  }

  Future<bool> _resetPassword(
    BuildContext context,
    _AdminUserRecord doc,
  ) async {
    final username = '${doc.data()['username'] ?? ''}';
    final role = '${doc.data()['role'] ?? 'employee'}';
    final isRootAdmin =
        username.trim().toLowerCase() == 'echelbee' &&
        const {'admin', 'superadmin'}.contains(role);
    if (!isRootAdmin && !const {'employee', 'admin'}.contains(role)) {
      return false;
    }
    final passwordController = TextEditingController();
    final confirmController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final newPassword = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Reset password · @$username'),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: passwordController,
                  obscureText: true,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'New password'),
                  validator: (value) => (value ?? '').length < 8
                      ? 'Use at least 8 characters.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm new password',
                  ),
                  validator: (value) => value != passwordController.text
                      ? 'The passwords do not match.'
                      : null,
                ),
                const SizedBox(height: 8),
                const Text(
                  'This password takes effect immediately. Other sessions will be signed out. The account holder can change it later from Profile.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, passwordController.text);
              }
            },
            child: const Text('Save password'),
          ),
        ],
      ),
    );
    if (newPassword == null) {
      passwordController.dispose();
      confirmController.dispose();
      return false;
    }

    try {
      final response = await callFsmBackend('adminSetEmployeePassword', {
        'userId': doc.id,
        'newPassword': newPassword,
      });
      if (response['success'] == true && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Password reset for @$username.')),
        );
        try {
          final requests = await FirebaseFirestore.instance
              .collection('passwordResetRequests')
              .where('username', isEqualTo: username)
              .get();
          final pending = requests.docs
              .where((request) => request.data()['status'] != 'resolved')
              .toList();
          for (var offset = 0; offset < pending.length; offset += 400) {
            final batch = FirebaseFirestore.instance.batch();
            for (final request in pending.skip(offset).take(400)) {
              batch.update(request.reference, {
                'status': 'resolved',
                'updatedByUid': currentUid,
                'resolvedAt': FieldValue.serverTimestamp(),
                'updatedAt': FieldValue.serverTimestamp(),
              });
            }
            await batch.commit();
          }
        } catch (error) {
          debugPrint('Could not close password reset request: $error');
        }
        return true;
      }
      return false;
    } on FirebaseException catch (error) {
      if (context.mounted) {
        final message = error.code == 'permission-denied'
            ? 'Your account cannot reset this password.'
            : error.code == 'invalid-argument'
            ? error.message ?? 'Choose a stronger password.'
            : 'Could not reset the password. Check your connection and try again.';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
      return false;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not reset the password. Try again.'),
          ),
        );
      }
      return false;
    } finally {
      passwordController.dispose();
      confirmController.dispose();
    }
  }

  Future<void> _openPasswordResetByUsername(BuildContext context) async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Find account'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
          decoration: const InputDecoration(labelText: 'Username'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (username == null || username.isEmpty || !context.mounted) return;
    final records = await _watchAdminUserRecords().first;
    if (!context.mounted) return;
    _AdminUserRecord? account;
    for (final record in records) {
      final data = record.data();
      if (const {'employee', 'admin', 'superadmin'}.contains(data['role']) &&
          '${data['username'] ?? ''}'.trim().toLowerCase() ==
              username.toLowerCase() &&
          data['isDeleted'] != true) {
        account = record;
        break;
      }
    }
    if (account == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No eligible active account matches that username.'),
          ),
        );
      }
      return;
    }
    await _resetPassword(context, account);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
        child: Row(
          children: [
            const Expanded(
              child: _SectionTitle(
                title: 'Employees',
                subtitle:
                    'Create usernames, hand over passwords, and manage access',
              ),
            ),
            FilledButton.icon(
              onPressed: () => _createAccount(context),
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Add'),
            ),
          ],
        ),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 8),
        child: _InfoStrip(
          text: 'Team accounts sign in with username and password. Employee and administrator reset requests appear here.',
        ),
      ),
      Expanded(
        child: StreamBuilder<List<_AdminUserRecord>>(
          stream: _watchAdminUserRecords(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(child: Text('Could not load accounts.'));
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final docs =
                snapshot.data!
                    .where(
                      (doc) =>
                          doc.data()['isDeleted'] != true &&
                          (doc.data()['role'] != 'employee' ||
                              currentEmployee(doc.data())),
                    )
                    .toList()
                  ..sort(
                    (a, b) => (a.data()['fullName'] as String? ?? '')
                        .toLowerCase()
                        .compareTo(
                          (b.data()['fullName'] as String? ?? '').toLowerCase(),
                        ),
                  );
            if (docs.isEmpty) {
              return const _EmptyState(
                icon: Icons.people_outline,
                title: 'No accounts yet',
                subtitle: 'Add an employee account to get started.',
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                _EmployeePasswordResetRequests(
                  administratorUid: currentUid,
                  onResetByUsername: (username) async {
                    _AdminUserRecord? account;
                    for (final record in docs) {
                      if (const {
                            'employee',
                            'admin',
                          }.contains(record.data()['role']) &&
                          '${record.data()['username'] ?? ''}'
                                  .trim()
                                  .toLowerCase() ==
                              username.toLowerCase() &&
                          username.toLowerCase() != 'echelbee') {
                        account = record;
                        break;
                      }
                    }
                    if (account == null) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'No eligible account matches that request.',
                            ),
                          ),
                        );
                      }
                      return false;
                    }
                    return _resetPassword(context, account);
                  },
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _openPasswordResetByUsername(context),
                    icon: const Icon(Icons.password_outlined),
                    label: const Text('Reset password by username'),
                  ),
                ),
                ...docs.map((doc) {
                  final data = doc.data();
                  final role = data['role'] as String? ?? 'employee';
                  final active = data['accountStatus'] == 'active';
                  final isRootAccount =
                      '${data['username'] ?? ''}'.toLowerCase() == 'echelbee';
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        child: Text(_initials(data['fullName'] as String?)),
                      ),
                      title: Text(
                        data['fullName'] as String? ?? 'Team member',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '@${data['username'] ?? '—'}  ·  ${role == 'admin' ? 'Administrator' : role.replaceAll('_', ' ')}  ·  ${active ? 'Active' : 'Disabled'}',
                          ),
                          if ((role == 'employee' || role == 'admin') &&
                              '${data['username'] ?? ''}'
                                      .trim()
                                      .toLowerCase() !=
                                  'echelbee') ...[
                            Text(
                              'Joined · ${employeeJoiningDate(data) == null ? '—' : employeeDateKey(employeeJoiningDate(data)!)}${employeeExitDate(data) == null ? '' : '  ·  Exit ${employeeDateKey(employeeExitDate(data)!)}'}',
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: _AdminEmployeeLocationSummary(
                                    userId: doc.id,
                                    employeeId:
                                        data['employeeId'] as String? ?? '',
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Fetch current location',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => unawaited(
                                    _requestEmployeeLocation(context, doc.id),
                                  ),
                                  icon: const Icon(Icons.my_location_outlined),
                                ),
                              ],
                            ),
                            _AdminEmployeeSessionSummary(userId: doc.id),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () =>
                                    unawaited(_resetPassword(context, doc)),
                                icon: const Icon(Icons.lock_reset_outlined),
                                label: const Text('Reset password'),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => unawaited(
                                  _signOutEmployeeEverywhere(context, doc),
                                ),
                                icon: const Icon(Icons.devices_outlined),
                                label: const Text('Sign out from all devices'),
                              ),
                            ),
                          ],
                        ],
                      ),
                      trailing: doc.id == currentUid
                          ? Icon(
                              Icons.verified_user_outlined,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (role == 'employee' && !isRootAccount)
                                  TextButton.icon(
                                    onPressed: () =>
                                        _moveEmployeeToTrash(context, doc),
                                    icon: const Icon(Icons.delete_outline),
                                    label: const Text('Delete'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: Theme.of(context)
                                          .colorScheme
                                          .error,
                                    ),
                                  ),
                                PopupMenuButton<String>(
                                  onSelected: (value) {
                                    if (value == 'attendance_exemption') {
                                      final now = DateTime.now().toUtc().add(
                                        const Duration(hours: 5, minutes: 30),
                                      );
                                      final today =
                                          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
                                      workflowForm(
                                        context,
                                        'Attendance exemption',
                                        {
                                          'Exemption': 'Enabled',
                                          'Start date': today,
                                          'End date': today,
                                          'Reason': '',
                                        },
                                        choices: {
                                          'Exemption': ['Enabled', 'Disabled'],
                                        },
                                        dates: {'Start date', 'End date'},
                                        multiline: {'Reason'},
                                      ).then((f) async {
                                        if (f == null) return;
                                        try {
                                          await callFsmBackend(
                                            'setEmployeeAttendanceExemption',
                                            {
                                              'userId': doc.id,
                                              'enabled':
                                                  f['Exemption'] == 'Enabled',
                                              'startDate': f['Start date'],
                                              'endDate': f['End date'],
                                              'reason': f['Reason'],
                                            },
                                          );
                                        } catch (e) {
                                          if (context.mounted)
                                            workflowMessage(context, e);
                                        }
                                      });
                                    }
                                    if (value == 'web_access') {
                                      callFsmBackend('setEmployeeWebAccess', {
                                        'userId': doc.id,
                                        'enabled':
                                            doc.data()['webAccessEnabled'] !=
                                            true,
                                      }).catchError((Object e) {
                                        if (context.mounted)
                                          workflowMessage(context, e);
                                        return <String, dynamic>{};
                                      });
                                    }
                                    if (value == 'edit')
                                      _editAccount(context, doc);
                                    if (value == 'toggle') {
                                      _changeStatus(context, doc);
                                    }
                                    if (value == 'reset_password') {
                                      _resetPassword(context, doc);
                                    }
                                    if (value == 'fetch_location') {
                                      _requestEmployeeLocation(context, doc.id);
                                    }
                                    if (value == 'sign_out_all') {
                                      unawaited(
                                        _signOutEmployeeEverywhere(
                                          context,
                                          doc,
                                        ),
                                      );
                                    }
                                    if (value == 'employee' ||
                                        value == 'admin') {
                                      _changeRole(context, doc, value);
                                    }
                                    if (value == 'salary') {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => PayrollManagementPage(
                                            administratorUid: currentUid,
                                            employeeId: doc.id,
                                          ),
                                        ),
                                      );
                                    }
                                    if (value == 'trash') {
                                      _moveEmployeeToTrash(context, doc);
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    if (role == 'employee')
                                      PopupMenuItem(
                                        value: 'web_access',
                                        child: Text(
                                          doc.data()['webAccessEnabled'] == true
                                              ? 'Disable employee web access'
                                              : 'Enable employee web access',
                                        ),
                                      ),
                                    if (role == 'employee')
                                      const PopupMenuItem(
                                        value: 'attendance_exemption',
                                        child: Text('Attendance exemption'),
                                      ),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Edit account details'),
                                    ),
                                    if (role == 'employee' && !isRootAccount)
                                      const PopupMenuItem(
                                        value: 'reset_password',
                                        child: Text('Reset password'),
                                      ),
                                    if (role == 'admin' && !isRootAccount)
                                      const PopupMenuItem(
                                        value: 'reset_password',
                                        child: Text('Reset password'),
                                      ),
                                    if (role == 'superadmin' && isRootAccount)
                                      const PopupMenuItem(
                                        value: 'reset_password',
                                        child: Text('Reset password'),
                                      ),
                                    if (role == 'employee' && active)
                                      const PopupMenuItem(
                                        value: 'fetch_location',
                                        child: Text('Fetch current location'),
                                      ),
                                    if (role == 'employee')
                                      const PopupMenuItem(
                                        value: 'sign_out_all',
                                        child: Text(
                                          'Sign out from all devices',
                                        ),
                                      ),
                                    PopupMenuItem(
                                      value: 'toggle',
                                      child: Text(
                                        active
                                            ? 'Disable account'
                                            : 'Activate account',
                                      ),
                                    ),
                                    if (role != 'admin')
                                      const PopupMenuItem(
                                        value: 'admin',
                                        child: Text('Make administrator'),
                                      ),
                                    if (role == 'admin')
                                      const PopupMenuItem(
                                        value: 'employee',
                                        child: Text('Make employee'),
                                      ),
                                    if (role == 'employee') ...[
                                      const PopupMenuItem(
                                        value: 'salary',
                                        child: Text('Configure salary'),
                                      ),
                                      if (!isRootAccount)
                                        const PopupMenuItem(
                                          value: 'trash',
                                          child: Text('Move employee to Trash'),
                                        ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                      onTap: role == 'employee'
                          ? () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => EmployeeAttendanceHistoryPage(
                                  employeeUid: doc.id,
                                  employeeName:
                                      data['fullName'] as String? ?? 'Employee',
                                  employeeId:
                                      data['employeeId'] as String? ?? '',
                                  administratorUid: currentUid,
                                ),
                              ),
                            )
                          : null,
                    ),
                  );
                }),
              ],
            );
          },
        ),
      ),
    ],
  );
}

String _employeeCode(String requested, String uid) => requested.trim().isEmpty
    ? 'EE-${uid.toUpperCase()}'
    : requested.trim().toUpperCase();

class _EmployeePasswordResetRequests extends StatelessWidget {
  const _EmployeePasswordResetRequests({
    required this.administratorUid,
    required this.onResetByUsername,
  });

  final String administratorUid;
  final Future<bool> Function(String username) onResetByUsername;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('passwordResetRequests')
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) return const SizedBox.shrink();
      if (!snapshot.hasData) {
        return const LinearProgressIndicator(minHeight: 2);
      }
      final requests =
          snapshot.data!.docs.where((request) {
            final status = request.data()['status'] as String? ?? 'pending';
            return status != 'resolved';
          }).toList()..sort((a, b) {
            final at = a.data()['createdAt'];
            final bt = b.data()['createdAt'];
            return (bt is Timestamp ? bt : Timestamp(0, 0)).compareTo(
              at is Timestamp ? at : Timestamp(0, 0),
            );
          });
      return Card(
        child: ExpansionTile(
          leading: const Icon(Icons.lock_reset_outlined),
          title: Text('Password reset requests · ${requests.length}'),
          subtitle: const Text(
            'Account requests awaiting an administrator reset',
          ),
          children: requests.isEmpty
              ? const [
                  ListTile(title: Text('No pending password reset requests.')),
                ]
              : requests.map((request) {
                  final row = request.data();
                  final username = '${row['username'] ?? ''}'.trim();
                  final createdAt = row['createdAt'];
                  final timestamp = createdAt is Timestamp
                      ? createdAt.toDate().toLocal().toString().substring(0, 16)
                      : 'Recently';
                  return ListTile(
                    title: Text('@$username'),
                    subtitle: Text('Requested $timestamp'),
                    trailing: FilledButton.tonalIcon(
                      onPressed: username.isEmpty
                          ? null
                          : () async {
                              final changed = await onResetByUsername(username);
                              if (!changed || !context.mounted) return;
                              try {
                                await request.reference.update({
                                  'status': 'resolved',
                                  'updatedByUid': administratorUid,
                                  'resolvedAt': FieldValue.serverTimestamp(),
                                  'updatedAt': FieldValue.serverTimestamp(),
                                });
                              } on FirebaseException catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        firestoreActionError(
                                          error,
                                          'Closing the password reset request',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.key_outlined),
                      label: const Text('Reset'),
                    ),
                  );
                }).toList(),
        ),
      );
    },
  );
}

String? _employeeCodeError(String? input) {
  final value = (input ?? '').trim();
  if (value.isEmpty) return null;
  return RegExp(r'^[A-Za-z0-9._-]{1,40}$').hasMatch(value)
      ? null
      : 'Use up to 40 letters, numbers, dots, dashes, or underscores.';
}

Future<void> _checkExistingEmployeeCode(String code, String uid) async {
  final profiles = await _loadPrimaryUserRecords();
  if (profiles.any(
    (profile) =>
        profile.id != uid &&
        profile.data()['role'] == 'employee' &&
        profile.data()['isDeleted'] != true &&
        '${profile.data()['employeeId'] ?? ''}'.trim().toUpperCase() == code,
  )) {
    throw StateError('That employee code is already in use.');
  }
}

class AdminEmployeeAttendancePage extends StatefulWidget {
  const AdminEmployeeAttendancePage({super.key, required this.currentUid});

  final String currentUid;

  @override
  State<AdminEmployeeAttendancePage> createState() =>
      _AdminEmployeeAttendancePageState();
}

class _AdminEmployeeAttendancePageState
    extends State<AdminEmployeeAttendancePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  );
  int _attendanceRevision = 0;

  void selectTab(int index) =>
      _tabController.animateTo(index.clamp(0, 2).toInt());

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Employees & attendance',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'Employee records, daily punches, and attendance corrections',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      TabBar(
        controller: _tabController,
        isScrollable: true,
        tabs: [
          Tab(icon: Icon(Icons.people_outline), text: 'Employees'),
          Tab(icon: Icon(Icons.fact_check_outlined), text: 'Attendance'),
          Tab(icon: Icon(Icons.event_available_outlined), text: 'Regularize'),
        ],
      ),
      Expanded(
        child: TabBarView(
          controller: _tabController,
          children: [
            AdminUsersPage(currentUid: widget.currentUid),
            AdminAttendancePage(
              key: ValueKey('attendance-$_attendanceRevision'),
              administratorUid: widget.currentUid,
            ),
            _AttendanceRegularizationPage(
              currentUid: widget.currentUid,
              onCompleted: () => setState(() => _attendanceRevision++),
            ),
          ],
        ),
      ),
    ],
  );
}

class _AttendanceRegularizationPage extends StatefulWidget {
  const _AttendanceRegularizationPage({
    required this.currentUid,
    required this.onCompleted,
  });

  final String currentUid;
  final VoidCallback onCompleted;

  @override
  State<_AttendanceRegularizationPage> createState() =>
      _AttendanceRegularizationPageState();
}

class _AttendanceRegularizationPageState
    extends State<_AttendanceRegularizationPage> {
  final Set<String> _dates = <String>{};
  final Set<String> _employeeUids = <String>{};
  final TextEditingController _reasonController = TextEditingController();
  bool _saving = false;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _availableEmployees =
      const [];

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _chooseDates() async {
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) {
        final pending = Set<String>.of(_dates);
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Select attendance dates'),
            content: SizedBox(
              width: 430,
              height: 510,
              child: Column(
                children: [
                  Expanded(
                    child: CalendarDatePicker(
                      initialDate: DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateUtils.dateOnly(DateTime.now()),
                      currentDate: DateUtils.dateOnly(DateTime.now()),
                      onDateChanged: (date) {
                        final key = _dateKey(date);
                        setDialogState(() {
                          if (pending.contains(key)) {
                            pending.remove(key);
                          } else if (pending.length < 31) {
                            pending.add(key);
                          }
                        });
                      },
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${pending.length} date(s) selected · tap calendar dates to add or remove',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 92,
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: (pending.toList()..sort())
                            .map(
                              (date) => InputChip(
                                label: Text(date),
                                onDeleted: () =>
                                    setDialogState(() => pending.remove(date)),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, pending),
                child: const Text('Use selected dates'),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() {
        _dates
          ..clear()
          ..addAll(selected);
      });
    }
  }

  Future<void> _chooseEmployees(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> employees,
  ) async {
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) {
        final pending = Set<String>.of(_employeeUids);
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Select employees'),
            content: SizedBox(
              width: 520,
              height: 480,
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => setDialogState(() {
                            pending
                              ..clear()
                              ..addAll(employees.map((doc) => doc.id));
                          }),
                          child: const Text('Select all active'),
                        ),
                        TextButton(
                          onPressed: () => setDialogState(pending.clear),
                          child: const Text('Clear selection'),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: employees.map((doc) {
                        final data = doc.data();
                        return CheckboxListTile(
                          value: pending.contains(doc.id),
                          title: Text(
                            data['fullName'] as String? ?? 'Employee',
                          ),
                          subtitle: Text(
                            'ID ${data['employeeId'] ?? '—'} · @${data['username'] ?? '—'}',
                          ),
                          onChanged: (checked) => setDialogState(() {
                            if (checked == true) {
                              pending.add(doc.id);
                            } else {
                              pending.remove(doc.id);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('${pending.length} employee(s) selected'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, pending),
                child: const Text('Use selected employees'),
              ),
            ],
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() {
        _employeeUids
          ..clear()
          ..addAll(selected);
      });
    }
  }

  String _employeeName(String uid) {
    for (final doc in _availableEmployees) {
      if (doc.id == uid) return '${doc.data()['fullName'] ?? 'Employee'}';
    }
    return 'Employee';
  }

  Future<void> _regularize() async {
    final selectedEmployees = _employeeUids.toSet();
    final dates = _dates.toList()..sort();
    final reason = _reasonController.text.trim();
    if (selectedEmployees.isEmpty || dates.isEmpty || reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Select employees, at least one date, and add a reason.',
          ),
        ),
      );
      return;
    }
    final names = _availableEmployees
        .where((doc) => selectedEmployees.contains(doc.id))
        .map((doc) => '${doc.data()['fullName'] ?? 'Employee'}')
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Regularize ${selectedEmployees.length} employees?'),
        content: SingleChildScrollView(
          child: Text(
            'Mark ${dates.length} selected date(s) as full-day present for:\n\n${names.join('\n')}\n\nOriginal punches remain unchanged. Each correction is logged with the reason.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Regularize selected'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      var saved = 0;
      var failed = 0;
      final errors = <String>[];
      for (final uid in selectedEmployees) {
        try {
          final result = await callFsmBackend('bulkAttendanceReview', {
            'userId': uid,
            'dates': dates,
            'decision': 'approve_present',
            'reason': reason,
          });
          final results = (result['results'] as List? ?? const [])
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
          saved += results.where((row) => row['saved'] == true).length;
          for (final row in results.where((row) => row['saved'] != true)) {
            failed++;
            errors.add(
              '${_employeeName(uid)} · ${row['date']}: ${row['message'] ?? 'Could not save'}',
            );
          }
        } catch (error) {
          failed += dates.length;
          errors.add('${_employeeName(uid)}: $error');
        }
      }
      widget.onCompleted();
      if (!mounted) return;
      if (failed == 0) {
        setState(() {
          _dates.clear();
          _employeeUids.clear();
          _reasonController.clear();
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failed == 0
                ? '$saved attendance record(s) regularized for ${selectedEmployees.length} employees.'
                : '$saved record(s) saved; $failed need review. ${errors.take(4).join(' · ')}',
          ),
          duration: const Duration(seconds: 10),
        ),
      );
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Regularizing attendance'),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not regularize attendance. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance.collection('users').snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Employee list could not be loaded.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final employees =
          snapshot.data!.docs.where((doc) {
            final data = doc.data();
            return doc.id != widget.currentUid &&
                data['role'] == 'employee' &&
                data['accountStatus'] == 'active' &&
                data['isDeleted'] != true &&
                currentEmployee(data);
          }).toList()..sort(
            (a, b) => ('${a.data()['fullName'] ?? ''}').toLowerCase().compareTo(
              ('${b.data()['fullName'] ?? ''}').toLowerCase(),
            ),
          );
      _availableEmployees = employees;
      if (employees.isEmpty) {
        return const Center(child: Text('No active employees are available.'));
      }
      final employeeIds = employees.map((doc) => doc.id).toSet();
      _employeeUids.removeWhere((uid) => !employeeIds.contains(uid));
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Regularize attendance',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Mark one or more past dates as a full day present. The original punches remain unchanged; each correction is saved with the administrator and reason.',
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: _saving
                        ? null
                        : () => _chooseEmployees(employees),
                    icon: const Icon(Icons.groups_outlined),
                    label: Text(
                      _employeeUids.isEmpty
                          ? 'Select employees'
                          : '${_employeeUids.length} employee(s) selected',
                    ),
                  ),
                  if (_employeeUids.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: employees
                          .where((doc) => _employeeUids.contains(doc.id))
                          .map(
                            (doc) => InputChip(
                              label: Text(
                                '${doc.data()['fullName'] ?? 'Employee'}',
                              ),
                              onDeleted: _saving
                                  ? null
                                  : () => setState(
                                      () => _employeeUids.remove(doc.id),
                                    ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _chooseDates,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(
                      _dates.isEmpty
                          ? 'Select dates'
                          : '${_dates.length} date(s) selected',
                    ),
                  ),
                  if (_dates.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: (_dates.toList()..sort())
                          .map(
                            (date) => InputChip(
                              label: Text(date),
                              onDeleted: _saving
                                  ? null
                                  : () => setState(() => _dates.remove(date)),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _reasonController,
                    enabled: !_saving,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Reason (required)',
                      hintText: 'For example: attendance verified from the service report',
                      alignLabelWithHint: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _saving ? null : _regularize,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.event_available_outlined),
                    label: Text(_saving ? 'Saving…' : 'Mark full day present'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _EditAccountDialog extends StatefulWidget {
  const _EditAccountDialog({required this.document});

  final _AdminUserRecord document;

  @override
  State<_EditAccountDialog> createState() => _EditAccountDialogState();
}

class _EditAccountDialogState extends State<_EditAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  late final Map<String, dynamic> _initial = widget.document.data();
  late final TextEditingController _name = TextEditingController(
    text: _initial['fullName'] as String? ?? '',
  );
  late final TextEditingController _employeeId = TextEditingController(
    text: _initial['employeeId'] as String? ?? '',
  );
  late final TextEditingController _email = TextEditingController(
    text: _initial['email'] as String? ?? '',
  );
  late final TextEditingController _mobile = TextEditingController(
    text: _initial['mobileNumber'] as String? ?? '',
  );
  late final TextEditingController _department = TextEditingController(
    text: _initial['department'] as String? ?? '',
  );
  late final TextEditingController _designation = TextEditingController(
    text: _initial['designation'] as String? ?? '',
  );
  late String _role = _initial['role'] as String? ?? 'employee';
  late String _status = _initial['accountStatus'] as String? ?? 'active';
  late DateTime _dateOfJoining =
      employeeJoiningDate(_initial) ?? DateTime.now();
  late DateTime? _exitDate = employeeExitDate(_initial);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _employeeId.dispose();
    _email.dispose();
    _mobile.dispose();
    _department.dispose();
    _designation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final username = '${_initial['username'] ?? ''}'.trim().toLowerCase();
      final authEmail =
          _initial['authLoginEmail'] as String? ??
          _authEmailForUsername(username);
      final db = FirebaseFirestore.instance;
      final directoryRef = db.collection('loginDirectory').doc(username);
      final code = _employeeCode(_employeeId.text, widget.document.id);
      if (_employeeCodeError(_employeeId.text) case final String error)
        throw StateError(error);
      final updatedAt = DateTime.now().toUtc();
      final profileChanges = <String, dynamic>{
        'fullName': _name.text.trim(),
        'employeeId': _role == 'employee' ? code : _employeeId.text.trim(),
        'email': _email.text.trim().isEmpty
            ? const {'__fsmOp': 'delete'}
            : _email.text.trim(),
        'mobileNumber': _mobile.text.trim(),
        'department': _department.text.trim(),
        'designation': _designation.text.trim(),
        'dateOfJoining': employeeDateKey(_dateOfJoining),
        'employmentStartDate': employeeDateKey(_dateOfJoining),
        'exitDate': _exitDate == null
            ? const {'__fsmOp': 'delete'}
            : employeeDateKey(_exitDate!),
        'employmentEndDate': _exitDate == null
            ? const {'__fsmOp': 'delete'}
            : employeeDateKey(_exitDate!),
        'exitDateAt': _exitDate == null
            ? const {'__fsmOp': 'delete'}
            : employeeExitDateBoundary(_exitDate!),
        'exitAccessUntil': _exitDate == null
            ? const {'__fsmOp': 'delete'}
            : employeeExitAccessBoundary(_exitDate!),
        'updatedAt': updatedAt,
      };
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': 'users/${widget.document.id}',
          'operation': 'update',
          'expectedRevision': widget.document.revision,
          'data': profileChanges,
        },
        if (_role == 'employee')
          {
            'path': 'employeeCodes/$code',
            'operation': 'set',
            'merge': false,
            'data': {'uid': widget.document.id, 'updatedAt': updatedAt},
          },
      ]);
      if (_role != _initial['role'] || _status != _initial['accountStatus']) {
        final batch = db.batch();
        batch.update(widget.document.reference, {
          'role': _role,
          'accountStatus': _status,
        });
        if (_status == 'active') {
          batch.set(directoryRef, {
            'uid': widget.document.id,
            'authEmail': authEmail,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        } else {
          batch.delete(directoryRef);
        }
        await batch.commit();
      }
      if (mounted) Navigator.of(context).pop();
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(
          () => _error = firestoreActionError(error, 'Saving these details'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickEmploymentDate({required bool exit}) async {
    final current = exit ? _exitDate : _dateOfJoining;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (exit) {
        _exitDate = picked;
      } else {
        _dateOfJoining = picked;
      }
    });
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboardType,
  }) => TextFormField(
    controller: controller,
    keyboardType: keyboardType,
    decoration: InputDecoration(labelText: label),
    validator: (value) =>
        label == 'Full name' && (value == null || value.trim().isEmpty)
        ? 'Enter a name.'
        : null,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit account details'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null) _NoticeBanner(text: _error!, isError: true),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Login username: @${_initial['username'] ?? '—'}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _field(_name, 'Full name'),
              _field(_employeeId, 'Employee ID'),
              _DateButton(
                label: 'Date of joining',
                value: employeeDateKey(_dateOfJoining),
                onTap: () => _pickEmploymentDate(exit: false),
              ),
              const SizedBox(height: 8),
              _DateButton(
                label: 'Employee exit date (optional)',
                value: _exitDate == null
                    ? 'Not set'
                    : employeeDateKey(_exitDate!),
                onTap: () => _pickEmploymentDate(exit: true),
              ),
              if (_exitDate != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _exitDate = null),
                    icon: const Icon(Icons.clear),
                    label: const Text('Clear exit date'),
                  ),
                ),
              const SizedBox(height: 8),
              _field(
                _email,
                'Contact email (optional)',
                keyboardType: TextInputType.emailAddress,
              ),
              _field(
                _mobile,
                'Mobile number',
                keyboardType: TextInputType.phone,
              ),
              _field(_department, 'Department'),
              _field(_designation, 'Designation'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: 'Access level'),
                items: const [
                  DropdownMenuItem(value: 'employee', child: Text('Employee')),
                  DropdownMenuItem(
                    value: 'admin',
                    child: Text('Administrator'),
                  ),
                ],
                onChanged: (value) => setState(() => _role = value ?? _role),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Account status'),
                items: const [
                  DropdownMenuItem(value: 'active', child: Text('Active')),
                  DropdownMenuItem(value: 'disabled', child: Text('Disabled')),
                ],
                onChanged: (value) =>
                    setState(() => _status = value ?? _status),
              ),
              const SizedBox(height: 8),
              Text(
                'The username is the sign-in identity and cannot be changed in this no-cost trial. Password recovery remains administrator-assisted.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Saving…' : 'Save changes'),
      ),
    ],
  );
}

class _CreateAccountDialog extends StatefulWidget {
  const _CreateAccountDialog({required this.createdByUid});

  final String createdByUid;

  @override
  State<_CreateAccountDialog> createState() => _CreateAccountDialogState();
}

class _CreateAccountDialogState extends State<_CreateAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _employeeId = TextEditingController();
  final _mobile = TextEditingController();
  final _department = TextEditingController();
  final _designation = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  DateTime _dateOfJoining = DateTime.now();
  String _role = 'employee';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _employeeId.dispose();
    _mobile.dispose();
    _department.dispose();
    _designation.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<FirebaseAuth> _provisioningAuth() async {
    const name = 'echelbee-account-provisioner';
    FirebaseApp app;
    try {
      app = Firebase.app(name);
    } on FirebaseException {
      app = await Firebase.initializeApp(
        name: name,
        options: Firebase.app().options,
      );
    }
    return FirebaseAuth.instanceFor(app: app);
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    final username = _username.text.trim().toLowerCase();
    if (username == 'echelbee') {
      setState(
        () => _error = 'That username is reserved for the root Admin account.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    FirebaseAuth? provisioner;
    User? createdUser;
    try {
      await TrashArchiveService.releaseArchivedUsername(username);
      final existingProfiles = await _loadPrimaryUserRecords();
      final activeDuplicate = existingProfiles.any((profile) {
        final data = profile.data();
        return '${data['username'] ?? ''}'.trim().toLowerCase() == username &&
            data['isDeleted'] != true;
      });
      if (activeDuplicate) {
        throw StateError('That username is already in use.');
      }

      provisioner = await _provisioningAuth();
      var authEmail = _authEmailForUsername(username);
      UserCredential credential;
      try {
        credential = await provisioner.createUserWithEmailAndPassword(
          email: authEmail,
          password: _password.text,
        );
      } on FirebaseAuthException catch (error) {
        if (error.code != 'email-already-in-use') rethrow;
        final suffix = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
        authEmail = '$username.$suffix@users.echelbee.invalid';
        credential = await provisioner.createUserWithEmailAndPassword(
          email: authEmail,
          password: _password.text,
        );
      }
      final accountUser = credential.user;
      if (accountUser == null) {
        throw StateError('The new sign-in account could not be verified.');
      }
      createdUser = accountUser;
      final uid = accountUser.uid;
      final code = _employeeCode(_employeeId.text, uid);
      if (_role == 'employee') await _checkExistingEmployeeCode(code, uid);
      final now = DateTime.now().toUtc();
      final profile = <String, dynamic>{
        'fullName': _name.text.trim(),
        'username': username,
        'authLoginEmail': authEmail,
        'employeeId': _role == 'employee' ? code : _employeeId.text.trim(),
        'mobileNumber': _mobile.text.trim(),
        'department': _department.text.trim(),
        'designation': _designation.text.trim(),
        'role': _role,
        'accountStatus': 'active',
        'dateOfJoining': employeeDateKey(_dateOfJoining),
        'employmentStartDate': employeeDateKey(_dateOfJoining),
        'createdByUid': widget.createdByUid,
        'createdAt': now,
        'updatedAt': now,
      };
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': 'users/$uid',
          'operation': 'set',
          'merge': false,
          'data': profile,
        },
        {
          'path': 'loginDirectory/$username',
          'operation': 'set',
          'merge': false,
          'data': {'uid': uid, 'authEmail': authEmail, 'updatedAt': now},
        },
        if (_role == 'employee')
          {
            'path': 'employeeCodes/$code',
            'operation': 'set',
            'merge': false,
            'data': {'uid': uid, 'updatedAt': now},
          },
      ]);
      await provisioner.signOut();
      if (mounted) Navigator.of(context).pop();
    } on FirebaseAuthException catch (error) {
      if (createdUser != null) await createdUser.delete();
      if (mounted) setState(() => _error = _authError(error));
    } on StateError catch (error) {
      if (createdUser != null) {
        try {
          await createdUser.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _error = '${error.message}');
    } on FirebaseException catch (error) {
      if (createdUser != null) {
        try {
          await createdUser.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(
          () => _error = firestoreActionError(error, 'Creating this account'),
        );
      }
    } catch (_) {
      if (createdUser != null) {
        try {
          await createdUser.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _error = 'Could not create this account. Try again.');
      }
    } finally {
      if (provisioner != null) {
        try {
          await provisioner.signOut();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _input(
    TextEditingController controller,
    String label,
    IconData icon, {
    bool obscure = false,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
  }) => TextFormField(
    controller: controller,
    obscureText: obscure,
    keyboardType: keyboardType,
    autocorrect: false,
    decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
    validator:
        validator ??
        (value) => (value == null || value.trim().isEmpty) ? 'Required.' : null,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create team account'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_error != null) _NoticeBanner(text: _error!, isError: true),
              _input(_name, 'Full name', Icons.person_outline),
              const SizedBox(height: 10),
              _input(
                _username,
                'Username',
                Icons.alternate_email,
                validator: (value) {
                  final input = (value ?? '').trim();
                  return RegExp(r'^[a-zA-Z0-9._-]{3,32}$').hasMatch(input)
                      ? null
                      : 'Use 3–32 letters, numbers, dots, dashes or underscores.';
                },
              ),
              const SizedBox(height: 10),
              _input(
                _employeeId,
                'Employee code (auto if blank)',
                Icons.badge_outlined,
                validator: _employeeCodeError,
              ),
              const SizedBox(height: 8),
              _DateButton(
                label: 'Date of joining',
                value: employeeDateKey(_dateOfJoining),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _dateOfJoining,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _dateOfJoining = picked);
                },
              ),
              const SizedBox(height: 10),
              _input(
                _mobile,
                'Mobile number (optional)',
                Icons.phone_outlined,
                validator: (_) => null,
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 10),
              _input(
                _department,
                'Department (optional)',
                Icons.apartment_outlined,
                validator: (_) => null,
              ),
              const SizedBox(height: 10),
              _input(
                _designation,
                'Designation (optional)',
                Icons.work_outline,
                validator: (_) => null,
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: 'Access level'),
                items: const [
                  DropdownMenuItem(value: 'employee', child: Text('Employee')),
                  DropdownMenuItem(
                    value: 'admin',
                    child: Text('Administrator'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _role = value ?? 'employee'),
              ),
              const SizedBox(height: 10),
              _input(
                _password,
                'Account password',
                Icons.lock_outline,
                obscure: true,
                validator: (value) => (value ?? '').length < 8
                    ? 'Use at least 8 characters.'
                    : null,
              ),
              const SizedBox(height: 10),
              _input(
                _confirmPassword,
                'Confirm password',
                Icons.lock_reset_outlined,
                obscure: true,
                validator: (value) =>
                    value != _password.text ? 'Passwords do not match.' : null,
              ),
              const SizedBox(height: 8),
              Text(
                'Set the employee’s sign-in password here. They can change it later from Profile. No email address is required.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _create,
        child: Text(_busy ? 'Creating…' : 'Create account'),
      ),
    ],
  );
}

class EmailVerificationPage extends StatefulWidget {
  const EmailVerificationPage({super.key, required this.user});
  final User user;

  @override
  State<EmailVerificationPage> createState() => _EmailVerificationPageState();
}

class _EmailVerificationPageState extends State<EmailVerificationPage> {
  bool _busy = false;
  String? _message;

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (mounted) {
        setState(() => _message = 'Verification link sent. Check your inbox.');
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) setState(() => _message = _authError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      await FirebaseAuth.instance.currentUser?.reload();
      if (mounted &&
          !(FirebaseAuth.instance.currentUser?.emailVerified ?? false)) {
        setState(
          () => _message =
              'Email not verified yet. Open the link, then check again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _MessagePage(
    icon: Icons.mark_email_unread_outlined,
    title: 'Verify your email',
    message:
        'We sent a verification link to ${widget.user.email ?? 'your email'}. Verify it to continue to the account approval step.',
    actionLabel: _busy ? 'Please wait…' : 'I’ve verified my email',
    onAction: _busy ? null : _check,
    secondaryLabel: _busy ? 'Sending…' : 'Resend verification email',
    onSecondary: _busy ? null : _resend,
    footer: _message,
  );
}

class PendingApprovalPage extends StatelessWidget {
  const PendingApprovalPage({
    super.key,
    required this.profile,
    required this.user,
  });
  final Map<String, dynamic> profile;
  final User user;

  @override
  Widget build(BuildContext context) => _MessagePage(
    icon: Icons.hourglass_top_rounded,
    title: 'Registration submitted',
    message:
        'Thanks, ${profile['fullName'] ?? 'there'}. Your employee account is waiting for administrator approval. You can sign in again after it is activated.',
    actionLabel: 'Sign out',
    onAction: () => FirebaseAuth.instance.signOut(),
    footer: 'Employee ID: ${profile['employeeId'] ?? '—'}',
  );
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.user, required this.profile});
  final User user;
  final Map<String, dynamic> profile;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _index = 0;
  String _sessionId = '';
  bool _monitoringStartRunning = false;
  bool _backgroundSetupShown = false;
  String? _deviceId;
  String? _hardwareDeviceId;
  String? _deviceLabel;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _sessionSubscription;
  Timer? _sessionHeartbeat;
  Timer? _locationPromptTimer;
  bool _sessionReady = false;
  bool _sessionLost = false;
  bool _sessionClaiming = false;
  bool _sessionHeartbeatBusy = false;
  bool _locationPromptOpen = false;
  String? _sessionError;

  String? get _sessionHardwareDeviceId {
    final hardwareId = _hardwareDeviceId;
    if (hardwareId != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(hardwareId)) {
      return hardwareId;
    }
    final deviceId = _deviceId;
    if (deviceId != null && RegExp(r'^[0-9a-f]{64,}$').hasMatch(deviceId)) {
      return deviceId.substring(0, 64);
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initializeEmployeeSession();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.profile['role'] == 'employee' &&
        _sessionReady &&
        !_sessionLost) {
      final deviceId = _deviceId;
      if (deviceId != null) unawaited(_heartbeatEmployeeSession(deviceId));
      unawaited(
        _startScheduledWorkMonitoring().then((_) => _checkLocationInactivity()),
      );
    }
  }

  Future<void> _initializeEmployeeSession() async {
    if (widget.profile['role'] == 'employee') {
      await _claimEmployeeSession();
      if (!mounted || !_sessionReady || _sessionLost) return;
      _locationPromptTimer?.cancel();
      _locationPromptTimer = Timer.periodic(
        const Duration(minutes: 7),
        (_) => unawaited(_checkLocationInactivity()),
      );
    } else {
      if (mounted) setState(() => _sessionReady = true);
    }
    if (!mounted || _sessionLost) return;
    if (widget.profile['role'] == 'employee') {
      await _flushPendingSupportEmails();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMethod<bool>('flushLocationOutbox');
      }
    }
    await _startScheduledWorkMonitoring();
    if (widget.profile['role'] == 'employee' && mounted && !_sessionLost) {
      unawaited(_checkLocationInactivity());
    }
  }

  Future<void> _claimEmployeeSession() async {
    if (_sessionClaiming || _sessionReady || _sessionLost) return;
    setState(() {
      _sessionClaiming = true;
      _sessionError = null;
    });
    final reference = FirebaseFirestore.instance
        .collection(kIsWeb ? 'employeeWebSessions' : 'activeEmployeeSessions')
        .doc(widget.user.uid);
    try {
      final deviceId = await _getOrCreateDeviceId();
      final hardwareDeviceId =
          _sessionHardwareDeviceId ??
          (deviceId.length >= 64 ? deviceId.substring(0, 64) : deviceId);
      final proofKey = 'employee_installation_proof_${widget.user.uid}';
      var proof = await _secureStorage.read(key: proofKey);
      if (proof == null) {
        proof = _createSessionId();
        await _secureStorage.write(key: proofKey, value: proof);
      }
      final result = await callFsmBackend(
        kIsWeb ? 'claimEmployeeWeb' : 'claimEmployeeDevice',
        {
          'deviceId': deviceId,
          'hardwareDeviceId': hardwareDeviceId,
          'proof': proof,
          'deviceLabel': (_deviceLabel ?? defaultTargetPlatform.name).characters
              .take(100)
              .toString(),
          'appVersion': _employeeAppVersion,
          'platform': defaultTargetPlatform.name,
        },
      );
      final claim = result;
      final token = claim['token'] as String?;
      if (token != null)
        await FirebaseAuth.instance.signInWithCustomToken(token);
      if (!mounted || _sessionLost) return;
      _sessionId = claim['sessionId'] as String;
      _deviceId = deviceId;
      _sessionSubscription = reference.snapshots().listen(
        (snapshot) {
          if (!mounted || _sessionLost || snapshot.metadata.isFromCache) return;
          if (!snapshot.exists ||
              snapshot.data()?['sessionId'] != _sessionId ||
              snapshot.data()?['deviceId'] != deviceId) {
            unawaited(_handleReplacedSession());
          }
        },
        onError: (Object error) {
          if (error is FirebaseException && error.code == 'permission-denied') {
            unawaited(_handleReplacedSession());
          }
        },
      );
      setState(() {
        _sessionReady = true;
        _sessionClaiming = false;
      });
      unawaited(_registerWorkflowNotifications());
      unawaited(_recordEmployeeSessionEvent('login'));
      _startSessionHeartbeat(deviceId);
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() {
        _sessionError = error.message;
        _sessionClaiming = false;
      });
    } on FirebaseException catch (error) {
      if (error.code == 'unauthenticated') {
        await _handleReplacedSession();
        return;
      }
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        try {
          final token = await widget.user.getIdTokenResult();
          final id = token.claims?[kIsWeb ? 'fsmWebSession' : 'fsmSession'];
          final cached = (await reference.get(
            const GetOptions(source: Source.cache),
          )).data();
          final last = cached?['updatedAt'];
          final age = last is Timestamp
              ? DateTime.now().difference(last.toDate())
              : null;
          if (id is String &&
              id.isNotEmpty &&
              cached?['sessionId'] == id &&
              cached?['deviceId'] == _deviceId &&
              cached?['status'] == 'active' &&
              age != null &&
              !age.isNegative &&
              age < _employeeSessionLease &&
              mounted) {
            _sessionId = id;
            _sessionSubscription = reference.snapshots().listen(
              (doc) {
                if (!doc.metadata.isFromCache &&
                    doc.data()?['sessionId'] != id) {
                  unawaited(_handleReplacedSession());
                }
              },
              onError: (Object e) {
                if (e is FirebaseException && e.code == 'permission-denied')
                  unawaited(_handleReplacedSession());
              },
            );
            setState(() {
              _sessionReady = true;
              _sessionClaiming = false;
            });
            _startSessionHeartbeat(_deviceId!);
            return;
          }
        } on FirebaseException {
          /* First sign-in requires connectivity. */
        }
      }
      if (!mounted) return;
      setState(() {
        _sessionError = error.code == 'already-exists'
            ? 'Another device is signed in. Ask an administrator to sign out all devices.'
            : error.code == 'not-found'
            ? 'Device registration is unavailable on the server. Contact the administrator.'
            : error.code == 'permission-denied'
            ? 'Could not verify this device session. Contact the administrator.'
            : 'Could not confirm your sign-in session. Connect to the internet and retry.';
        _sessionClaiming = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sessionError = 'Could not confirm your sign-in session. Try again.';
        _sessionClaiming = false;
      });
    }
  }

  Future<void> _registerWorkflowNotifications() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final token = await const MethodChannel('in.echelbee.fsm/counterCapture')
          .invokeMethod<String>('getNotificationToken');
      if (token != null)
        await callFsmBackend('registerNotificationDevice', {
          'token': token,
          'platform': 'android',
        });
    } catch (_) {
      /* The in-app inbox remains available. */
    }
  }

  Future<String> _getOrCreateDeviceId() async {
    final key = 'registered_employee_device_${widget.user.uid}';
    String? stableDeviceId;
    String? deviceLabel;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final profile = await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMapMethod<String, dynamic>('getStableDeviceProfile', {
              'uid': widget.user.uid,
            });
        stableDeviceId = profile?['deviceId'] as String?;
        deviceLabel = profile?['deviceLabel'] as String?;
      } on PlatformException {
        // Secure storage remains the compatibility fallback for older phones.
      }
    }
    _hardwareDeviceId = stableDeviceId;
    _deviceLabel = deviceLabel;

    String? saved;
    try {
      saved = await _secureStorage.read(key: key);
    } on PlatformException {
      // A stable Android ID avoids creating a new session on storage-key errors.
    }
    if (saved != null && RegExp(r'^[0-9a-f]{128}$').hasMatch(saved)) {
      saved = saved.substring(0, 64);
      await _secureStorage.write(key: key, value: saved);
    }
    if (saved != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(saved)) {
      _deviceId = saved;
      return saved;
    }
    if (stableDeviceId != null &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(stableDeviceId)) {
      _deviceId = stableDeviceId;
      try {
        await _secureStorage.write(key: key, value: stableDeviceId);
      } on PlatformException {
        // The hashed hardware identity remains stable without secure storage.
      }
      return stableDeviceId;
    }
    // Firestore validates both device identifiers as 64-character SHA-256
    // hex strings. A 128-character fallback made the session write fail with
    // permission-denied on devices where the native Android ID was unavailable.
    final created = _createSessionId();
    try {
      await _secureStorage.write(key: key, value: created);
    } on PlatformException {
      throw StateError(
        'This device could not securely register a sign-in session. Contact the administrator to reset the session.',
      );
    }
    _deviceId = created;
    return created;
  }

  Future<void> _recordEmployeeSessionEvent(String event) async {
    if (widget.profile['role'] != 'employee') return;
    try {
      await FirebaseFirestore.instance.collection('employeeSessionEvents').add({
        'userId': widget.user.uid,
        'event': event,
        'deviceIdHash': _sessionHardwareDeviceId ?? _deviceId ?? '',
        'deviceLabel': _deviceLabel ?? defaultTargetPlatform.name,
        'platform': defaultTargetPlatform.name,
        'appVersion': _employeeAppVersion,
        'eventAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException {
      // Auditing is best-effort and never blocks a sign-in or sign-out.
    }
  }

  void _startSessionHeartbeat(String deviceId) {
    _sessionHeartbeat?.cancel();
    _sessionHeartbeat = Timer.periodic(const Duration(minutes: 10), (_) {
      unawaited(_heartbeatEmployeeSession(deviceId));
    });
  }

  Future<void> _heartbeatEmployeeSession(String deviceId) async {
    if (_sessionHeartbeatBusy || !_sessionReady || _sessionLost) return;
    _sessionHeartbeatBusy = true;
    final reference = FirebaseFirestore.instance
        .collection(kIsWeb ? 'employeeWebSessions' : 'activeEmployeeSessions')
        .doc(widget.user.uid);
    try {
      final stillOwned = await FirebaseFirestore.instance.runTransaction<bool>((
        transaction,
      ) async {
        final session = await transaction.get(reference);
        if (!session.exists ||
            session.data()?['sessionId'] != _sessionId ||
            session.data()?['deviceId'] != deviceId) {
          return false;
        }
        transaction.update(reference, {
          'lastActivityAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        return true;
      });
      if (!stillOwned) await _handleReplacedSession();
    } on FirebaseException {
      // The Firestore persistent write queue retries this heartbeat on reconnect.
    } finally {
      _sessionHeartbeatBusy = false;
    }
  }

  Future<void> _handleReplacedSession() async {
    if (_sessionLost) return;
    _sessionLost = true;
    _sessionHeartbeat?.cancel();
    _locationPromptTimer?.cancel();
    await _sessionSubscription?.cancel();
    await _stopDeviceMonitoring();
    if (FirebaseAuth.instance.currentUser?.uid == widget.user.uid) {
      await FirebaseAuth.instance.signOut();
    }
    if (mounted) {
      setState(() => _sessionReady = false);
    }
  }

  Future<void> _releaseEmployeeSession() async {
    if (widget.profile['role'] != 'employee') return;
    _sessionHeartbeat?.cancel();
    _locationPromptTimer?.cancel();
    await _sessionSubscription?.cancel();
    final reference = FirebaseFirestore.instance
        .collection(kIsWeb ? 'employeeWebSessions' : 'activeEmployeeSessions')
        .doc(widget.user.uid);
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(reference);
        if (snapshot.data()?['sessionId'] == _sessionId) {
          transaction.delete(reference);
        }
      });
    } on FirebaseException {
      // Auth sign-out should still complete when the device is offline.
    }
  }

  Future<void> _stopDeviceMonitoring() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    const monitoring = MethodChannel('in.echelbee.fsm/monitoring');
    try {
      await Future.wait([
        monitoring.invokeMethod<bool>('stopLocation'),
        monitoring.invokeMethod<bool>('stopCallMonitoring'),
      ]);
    } on PlatformException {
      // The account is leaving this app instance.
    }
  }

  Future<void> _signOut() async {
    // Stop Android location callbacks before releasing the login session.
    await _stopDeviceMonitoring();
    if (widget.profile['role'] == 'employee') {
      try {
        await FirebaseFirestore.instance
            .collection('monitoringPreferences')
            .doc(widget.user.uid)
            .set({
              'userId': widget.user.uid,
              'locationEnabled': false,
              'callsEnabled': false,
              'updatedAt': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
      } on FirebaseException {
        // Stopping device collection remains the priority if the network is down.
      }
    }
    await _recordEmployeeSessionEvent('logout');
    await _releaseEmployeeSession();
    await clearMilesWebSession();
    try {
      await FirebaseAuth.instance.signOut();
    } on FirebaseAuthException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not sign out. Try again.')),
        );
      }
      return;
    }
    await _stopDeviceMonitoring();
  }

  Future<void> _startScheduledWorkMonitoring() async {
    if (kIsWeb ||
        widget.profile['role'] != 'employee' ||
        _monitoringStartRunning)
      return;
    _monitoringStartRunning = true;
    var refreshAfterSetup = false;
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        final requestKey = 'location_permission_requested_${widget.user.uid}';
        if (await _secureStorage.read(key: requestKey) != 'true') {
          await _secureStorage.write(key: requestKey, value: 'true');
          permission = await Geolocator.requestPermission();
        }
      }
      final locationGranted =
          permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
      if (locationGranted) {
        await _clearPermissionDenials('location');
      }

      // Request phone access even if location was declined. Android presents
      // only its own permission dialogs; no in-app permission page is shown.
      if (!mounted || FirebaseAuth.instance.currentUser?.uid != widget.user.uid)
        return;
      final state = await const MethodChannel('in.echelbee.fsm/monitoring')
          .invokeMapMethod<String, dynamic>('startWorkMonitoring', {
            'uid': widget.user.uid,
            'employeeName': widget.profile['fullName'] ?? 'Employee',
            'sessionId': _sessionId,
          });
      final callsGranted = state?['calls'] == true && state?['numbers'] == true;
      if (callsGranted) {
        await _clearPermissionDenials('calls');
      } else {
        await _recordPermissionDenial('calls');
      }

      if (!_backgroundSetupShown &&
          mounted &&
          defaultTargetPlatform == TargetPlatform.android) {
        _backgroundSetupShown = true;
        refreshAfterSetup = await showBackgroundAccessSetup(
          context,
          onlyIfIncomplete: true,
        );
      }

      if (state?['started'] != true) {
        await const MethodChannel('in.echelbee.fsm/monitoring')
            .invokeMethod<bool>('stopLocation');
      }
      await FirebaseFirestore.instance
          .collection('monitoringPreferences')
          .doc(widget.user.uid)
          .set({
            'userId': widget.user.uid,
            'locationEnabled': state?['started'] == true,
            'callsEnabled': callsGranted && state?['started'] == true,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
    } on PlatformException {
      // Keep access failures out of employee pages; support gets a Firestore
      // alert after repeated denials.
    } catch (_) {
      // Sign-in remains available if a permission or network request fails.
    } finally {
      _monitoringStartRunning = false;
      if (refreshAfterSetup && mounted)
        unawaited(_startScheduledWorkMonitoring());
    }
  }

  Future<void> _checkLocationInactivity() async {
    if (!mounted ||
        kIsWeb ||
        widget.profile['role'] != 'employee' ||
        !_sessionReady ||
        _sessionLost ||
        _locationPromptOpen) {
      return;
    }
    final day = _dateKey(DateTime.now());
    final attendance = FirebaseFirestore.instance.collection('attendance');
    try {
      final results = await Future.wait([
        attendance.doc('${widget.user.uid}_${day}_in').get(),
        attendance.doc('${widget.user.uid}_${day}_out').get(),
      ]);
      final checkedIn =
          results[0].exists && results[0].data()?['voided'] != true;
      final checkedOut =
          results[1].exists && results[1].data()?['voided'] != true;
      if (!checkedIn || checkedOut || !mounted) return;

      final locationEnabled = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      final hasForegroundPermission =
          permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
      final monitoringPreference = await FirebaseFirestore.instance
          .collection('monitoringPreferences')
          .doc(widget.user.uid)
          .get();
      final serviceStarted =
          monitoringPreference.data()?['locationEnabled'] == true;
      final latestLocation = await FirebaseFirestore.instance
          .collection('currentLocations')
          .doc(widget.user.uid)
          .get();
      final latestCapturedAt = latestLocation.data()?['capturedAt'];
      final latestFixAge = latestCapturedAt is Timestamp
          ? DateTime.now().toUtc().difference(latestCapturedAt.toDate().toUtc())
          : null;
      final settings = await FirebaseFirestore.instance
          .collection('appSettings')
          .doc('organization')
          .get();
      final intervalMinutes =
          ((settings.data()?['locationFetchIntervalMinutes'] as num?)
                      ?.toInt() ??
                  7)
              .clamp(1, 1440);
      final freshnessLimit = Duration(minutes: intervalMinutes * 2 + 3);
      final hasFreshFix =
          latestFixAge != null &&
          latestFixAge >= const Duration(seconds: -30) &&
          latestFixAge <= freshnessLimit;
      final checkInAt = results[0].data()?['eventAt'];
      final withinInitialFixGrace =
          checkInAt is Timestamp &&
          DateTime.now().toUtc().difference(checkInAt.toDate().toUtc()) >=
              const Duration(seconds: -30) &&
          DateTime.now().toUtc().difference(checkInAt.toDate().toUtc()) <
              const Duration(minutes: 3);
      final promptKey = 'location_inactivity_prompts_${widget.user.uid}_$day';
      final lastPromptKey =
          'location_inactivity_last_prompt_${widget.user.uid}_$day';
      if (locationEnabled && hasForegroundPermission && serviceStarted) {
        if (hasFreshFix) {
          await _secureStorage.delete(key: promptKey);
          await _secureStorage.delete(key: lastPromptKey);
          await _resolveEmployeeSupportAlert(
            widget.user.uid,
            'location_not_updated',
            day,
          );
        }
        // A delayed server update is a sync/coverage issue, not a reason to
        // ask for permission that the employee has already granted. The
        // foreground service reports repeated capture or upload failures.
        return;
      }
      if (withinInitialFixGrace && locationEnabled && hasForegroundPermission) {
        return;
      }

      final now = DateTime.now();
      final lastPrompt = DateTime.tryParse(
        await _secureStorage.read(key: lastPromptKey) ?? '',
      );
      if (lastPrompt != null &&
          now.difference(lastPrompt) < const Duration(minutes: 7)) {
        return;
      }
      final previous =
          int.tryParse(await _secureStorage.read(key: promptKey) ?? '0') ?? 0;
      if (previous >= 3) {
        await _sendLocationInactivityAlert(previous);
        return;
      }

      final attempt = previous + 1;
      await _secureStorage.write(key: promptKey, value: '$attempt');
      await _secureStorage.write(
        key: lastPromptKey,
        value: now.toIso8601String(),
      );
      if (!mounted || _sessionLost) return;
      _locationPromptOpen = true;
      final issue = !locationEnabled
          ? 'Phone location is turned off.'
          : !hasForegroundPermission
          ? 'Location permission is missing.'
          : !serviceStarted
          ? 'The work location service did not start.'
          : 'Location access is unavailable.';
      final openSettings = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Turn on location'),
          content: Text(
            '$issue Resolve it so the app can record location during your active shift. '
            'Prompt $attempt of 3.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Open settings'),
            ),
          ],
        ),
      );
      if (openSettings == true && mounted) {
        try {
          if (!locationEnabled) {
            await Geolocator.openLocationSettings();
          } else {
            await Geolocator.openAppSettings();
          }
        } catch (_) {
          // The next check can offer the settings link again.
        }
      }
      _locationPromptOpen = false;
      if (!mounted || _sessionLost) return;

      final locationNowEnabled = await Geolocator.isLocationServiceEnabled();
      final permissionNow = await Geolocator.checkPermission();
      final permissionNowGranted =
          permissionNow == LocationPermission.whileInUse ||
          permissionNow == LocationPermission.always;
      if (locationNowEnabled && permissionNowGranted) {
        await _secureStorage.delete(key: promptKey);
        await _secureStorage.delete(key: lastPromptKey);
        await _resolveEmployeeSupportAlert(
          widget.user.uid,
          'location_not_updated',
          day,
        );
      } else if (attempt >= 3) {
        await _sendLocationInactivityAlert(attempt);
      }
    } on FirebaseException {
      // Attendance status may be temporarily unavailable; do not prompt unless
      // an active check-in is confirmed.
    } on PlatformException {
      _locationPromptOpen = false;
    } catch (_) {
      _locationPromptOpen = false;
    }
  }

  Future<void> _sendLocationInactivityAlert(int attempts) async {
    final timestamp = _indiaTimestamp(DateTime.now());
    final locationEnabled = await Geolocator.isLocationServiceEnabled();
    final permission = await Geolocator.checkPermission();
    final issue = !locationEnabled
        ? 'The device location setting remained off'
        : permission != LocationPermission.whileInUse &&
              permission != LocationPermission.always
        ? 'Location permission remained unavailable'
        : 'The work location service or fresh location updates remained unavailable';
    await _createEmployeeSupportAlert(
      user: widget.user,
      employeeName: widget.profile['fullName'] as String? ?? 'Employee',
      type: 'location_not_updated',
      message:
          '$issue after $attempts prompts during the active shift. '
          'Last checked: $timestamp.',
      denialCount: attempts,
    );
  }

  Future<void> _clearPermissionDenials(String permissionType) async {
    await _secureStorage.delete(
      key: '${permissionType}_denials_${widget.user.uid}',
    );
  }

  Future<void> _recordPermissionDenial(String permissionType) async {
    final key = '${permissionType}_denials_${widget.user.uid}';
    final previous =
        int.tryParse(await _secureStorage.read(key: key) ?? '0') ?? 0;
    final count = previous + 1;
    await _secureStorage.write(key: key, value: '$count');
    if (count >= 3) {
      await _createEmployeeSupportAlert(
        user: widget.user,
        employeeName: widget.profile['fullName'] as String? ?? 'Employee',
        type: switch (permissionType) {
          'location' => 'location_permission_denied',
          'location_services' => 'location_services_off',
          _ => 'calls_permission_denied',
        },
        message: permissionType == 'location_services'
            ? 'Phone location services were off on three sign-ins.'
            : 'Employee has not granted $permissionType access after three sign-ins.',
        denialCount: count,
      );
    }
  }

  Future<void> _createEmployeeSupportAlert({
    required User user,
    required String employeeName,
    required String type,
    required String message,
    int? denialCount,
  }) async {
    final now = DateTime.now();
    final day = _dateKey(now);
    final emailAlertId = '${user.uid}_${type}_$day';
    final alerts = FirebaseFirestore.instance.collection('supportAlerts');
    final localDocKey = 'support_alert_doc_${user.uid}_${type}_$day';
    var documentId = await _secureStorage.read(key: localDocKey);
    if (documentId == null || documentId.isEmpty) {
      documentId = '${emailAlertId}_${alerts.doc().id}';
      await _secureStorage.write(key: localDocKey, value: documentId);
    }
    final createdKey = 'support_alert_created_$documentId';
    final reference = alerts.doc(documentId);
    final timestamp = _indiaTimestamp(now);
    Map<String, dynamic>? lastLocation;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('currentLocations')
          .doc(user.uid)
          .get(const GetOptions(source: Source.cache));
      final location = snapshot.data();
      if (location != null && location['userId'] == user.uid) {
        lastLocation = {
          if (location['latitude'] is num) 'latitude': location['latitude'],
          if (location['longitude'] is num) 'longitude': location['longitude'],
          if (location['accuracyMeters'] is num)
            'accuracyMeters': location['accuracyMeters'],
          if (location['capturedAt'] is Timestamp)
            'capturedAtMillis':
                (location['capturedAt'] as Timestamp).millisecondsSinceEpoch,
        };
      }
    } catch (_) {
      // A local incident can still be queued if the location cache is empty.
    }
    if (await _secureStorage.read(key: createdKey) != 'true') {
      await _secureStorage.write(key: createdKey, value: 'true');
      final data = <String, dynamic>{
        'userId': user.uid,
        'employeeName': employeeName,
        'employeeId': widget.profile['employeeId'] as String? ?? '',
        'designation': widget.profile['designation'] as String? ?? '',
        'deviceModel': defaultTargetPlatform.name,
        'attendanceStatus': 'checked_in',
        'alertType': type,
        'message': message,
        'failureReason': message,
        'firstFailureAt': timestamp,
        'lastFailureAt': timestamp,
        'failureTimestamps': [timestamp],
        'lastLocation': lastLocation,
        'denialCount': denialCount ?? 3,
        'reminderCount': denialCount ?? 0,
        'status': 'open',
        'emailStatus': 'pending',
        'escalatedAt': FieldValue.serverTimestamp(),
        'createdAt': FieldValue.serverTimestamp(),
      };
      // Firestore persists Android writes locally and uploads them when the
      // device reconnects, so do not block the employee UI on server acks.
      unawaited(
        reference
            .set(data)
            .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
      );
    }
    final pendingEmailKey = 'pending_support_email_$documentId';
    await _secureStorage.write(
      key: pendingEmailKey,
      value: jsonEncode({
        'alertId': documentId,
        'uid': user.uid,
        'employeeName': employeeName,
        'alertType': type,
        'message': message,
        'denialCount': denialCount ?? 3,
        'documentId': documentId,
      }),
    );
    await _deliverPendingSupportEmail(pendingEmailKey);
  }

  Future<void> _flushPendingSupportEmails() async {
    final values = await _secureStorage.readAll();
    for (final key in values.keys.where(
      (key) => key.startsWith('pending_support_email_'),
    )) {
      await _deliverPendingSupportEmail(key);
    }
  }

  Future<void> _deliverPendingSupportEmail(String key) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final encoded = await _secureStorage.read(key: key);
    if (encoded == null) return;
    try {
      final payload = jsonDecode(encoded) as Map<String, dynamic>;
      final sent = await const MethodChannel('in.echelbee.fsm/monitoring')
          .invokeMethod<bool>('sendSupportAlertEmail', {
            'alertId': payload['alertId'],
            'uid': payload['uid'],
            'employeeName': payload['employeeName'],
            'alertType': payload['alertType'],
            'message': payload['message'],
            'denialCount': payload['denialCount'],
          });
      final reference = FirebaseFirestore.instance
          .collection('supportAlerts')
          .doc(payload['documentId'] as String);
      if (sent == true) {
        await _secureStorage.delete(key: key);
        unawaited(
          reference
              .update({
                'emailStatus': 'sent',
                'emailSentAt': FieldValue.serverTimestamp(),
              })
              .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
      } else {
        unawaited(
          reference
              .update({'emailStatus': 'failed'})
              .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        );
      }
    } on PlatformException {
      // Retain the local outbox record and retry on the next foreground pass.
    } on FirebaseException {
      // The queued alert and local email outbox remain available for retry.
    } on FormatException {
      // Do not prevent sign-in if a device outbox entry is malformed.
    } catch (_) {
      // A mail transport problem must not block attendance or sign-in.
    }
  }

  Future<void> _resolveEmployeeSupportAlert(
    String uid,
    String type,
    String day,
  ) async {
    final localDocKey = 'support_alert_doc_${uid}_${type}_$day';
    final documentId = await _secureStorage.read(key: localDocKey);
    if (documentId == null || documentId.isEmpty) return;
    unawaited(
      FirebaseFirestore.instance
          .collection('supportAlerts')
          .doc(documentId)
          .update({
            'status': 'resolved',
            'resolvedAt': FieldValue.serverTimestamp(),
            'recoveredAt': FieldValue.serverTimestamp(),
          })
          .then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationPromptTimer?.cancel();
    _sessionHeartbeat?.cancel();
    unawaited(_sessionSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.profile['role'] == 'employee' && !_sessionReady) {
      if (_sessionLost) {
        return const _MessagePage(
          title: 'Signed in on another device',
          message: 'This session has been signed out because this account was opened elsewhere.',
          actionLabel: 'Return to sign in',
          onAction: null,
        );
      }
      return Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_sessionClaiming || _sessionError == null)
                    const CircularProgressIndicator()
                  else
                    const Icon(Icons.devices_outlined, size: 40),
                  const SizedBox(height: 16),
                  Text(
                    _sessionClaiming || _sessionError == null
                        ? 'Securing your sign-in'
                        : 'Could not secure this sign-in',
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  if (_sessionError != null) ...[
                    const SizedBox(height: 8),
                    Text(_sessionError!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _sessionClaiming
                          ? null
                          : _initializeEmployeeSession,
                      child: const Text('Retry'),
                    ),
                    TextButton(
                      onPressed: () => FirebaseAuth.instance.signOut(),
                      child: const Text('Return to sign in'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }
    final pages = <Widget>[
      DashboardTab(
        user: widget.user,
        profile: widget.profile,
        sessionId: _sessionId,
        onNavigate: (index) => setState(() => _index = index),
      ),
      AttendanceTab(
        user: widget.user,
        employeeName: widget.profile['fullName'] as String? ?? 'Employee',
        profile: widget.profile,
        sessionId: _sessionId,
      ),
      LeaveTab(user: widget.user, profile: widget.profile),
      ServiceCallsTab(user: widget.user),
      ProfileTab(
        profile: widget.profile,
        user: widget.user,
        onSignOut: _signOut,
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 900;
            final elegant = _isElegantTheme(_portalTheme.value);
            return Row(
              children: [
                if (wide && elegant)
                  _PortalSidebar(
                    role: 'Employee portal',
                    displayName:
                        widget.profile['fullName'] as String? ?? 'Employee',
                    destinations: _employeeNavigation,
                    selectedIndex: _index,
                    onSelect: (value) => setState(() => _index = value),
                  ),
                Expanded(
                  child: Column(
                    children: [
                      _PortalHeader(
                        role: 'Employee portal',
                        name:
                            widget.profile['fullName'] as String? ?? 'Employee',
                        pageTitle: _employeeNavigation[_index].label,
                        onNotifications: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                NotificationsPage(userId: widget.user.uid),
                          ),
                        ),
                        onSignOut: _signOut,
                      ),
                      if (wide && !elegant)
                        _PortalTopNavigation(
                          destinations: _employeeNavigation,
                          selectedIndex: _index,
                          onSelect: (value) => setState(() => _index = value),
                        ),
                      Expanded(
                        child: IndexedStack(
                          index: _index,
                          children: [
                            for (final (index, page) in pages.indexed)
                              HeroMode(enabled: index == _index, child: page),
                          ],
                        ),
                      ),
                      if (!wide)
                        NavigationBar(
                          selectedIndex: _index,
                          onDestinationSelected: (value) =>
                              setState(() => _index = value),
                          destinations: _employeeNavigation
                              .map((item) => item.destination)
                              .toList(),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class DashboardTab extends StatelessWidget {
  const DashboardTab({
    super.key,
    required this.user,
    required this.profile,
    required this.sessionId,
    required this.onNavigate,
  });
  final User user;
  final Map<String, dynamic> profile;
  final String sessionId;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    final today = indiaBusinessDateKey(DateTime.now());
    final palette = _portalPalettes[_portalTheme.value]!;
    final elegantHeroText = palette.isElegant;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
      children: [
        Text(
          'Good ${_greeting()}, ${_firstName(profile['fullName'] as String?)}',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          _friendlyDate(DateTime.now()),
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        const _AttendanceScheduleCard(checkInAt: null),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: palette.secondary,
            gradient: palette.isElegant
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _isDarkTheme(_portalTheme.value)
                        ? const [Color(0xFF3A2922), Color(0xFF66402E)]
                        : const [Color(0xFF713C2B), Color(0xFFAE5B36)],
                  )
                : null,
            borderRadius: BorderRadius.circular(palette.isElegant ? 20 : 10),
            border: Border.all(
              color: elegantHeroText ? Colors.transparent : palette.outline,
            ),
            boxShadow: palette.isElegant && !_isDarkTheme(_portalTheme.value)
                ? [
                    BoxShadow(
                      color: palette.primary.withValues(alpha: .13),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ]
                : const [],
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your workday, in one place',
                        style: TextStyle(
                          color: elegantHeroText
                              ? Colors.white
                              : palette.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Check in, review assignments and keep your team updated.',
                        style: TextStyle(
                          color: elegantHeroText
                              ? Colors.white.withValues(alpha: .78)
                              : palette.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _DailyPunchButton(
                        user: user,
                        sessionId: sessionId,
                        employeeName:
                            profile['fullName'] as String? ?? 'Employee',
                        employeeId: profile['employeeId'] as String? ?? '',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(
                  Icons.verified_user_outlined,
                  color: elegantHeroText
                      ? Colors.white.withValues(alpha: .88)
                      : palette.primary,
                  size: 48,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _SummaryCard(
                icon: Icons.timer_outlined,
                label: 'Today’s attendance',
                stream: FirebaseFirestore.instance
                    .collection('attendance')
                    .where('userId', isEqualTo: user.uid)
                    .where('workDate', isEqualTo: today)
                    .snapshots(),
                value: (snapshot) => snapshot.docs.isEmpty
                    ? 'Not marked'
                    : '${snapshot.docs.length} event${snapshot.docs.length == 1 ? '' : 's'}',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _SummaryCard(
                icon: Icons.assignment_outlined,
                label: 'Assigned work',
                stream: FirebaseFirestore.instance
                    .collection('serviceCalls')
                    .where('assignedEngineerUids', arrayContains: user.uid)
                    .where('isDeleted', isEqualTo: false)
                    .snapshots(),
                value: (snapshot) =>
                    '${snapshot.docs.where((doc) => doc.data()['status'] != 'completed').length} open',
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _EmployeeWorkspaceLauncher(onNavigate: onNavigate),
        const SizedBox(height: 22),
        const _SectionTitle(
          title: 'Quick actions',
          subtitle: 'Common tasks for your day',
        ),
        const SizedBox(height: 10),
        _QuickAction(
          icon: Icons.event_available_outlined,
          title: 'Request leave',
          subtitle: 'Send a request to your manager',
          onTap: () => onNavigate(2),
        ),
        _QuickAction(
          icon: Icons.calendar_month_outlined,
          title: 'Holiday calendar',
          subtitle: 'Review company holidays',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => EmployeeHolidayCalendarPage(userId: user.uid),
            ),
          ),
        ),
        _QuickAction(
          icon: Icons.assignment_outlined,
          title: 'View assigned work',
          subtitle: 'See service calls assigned to you',
          onTap: () => onNavigate(3),
        ),
        _QuickAction(
          icon: Icons.person_outline,
          title: 'My profile',
          subtitle: 'Review your employee details',
          onTap: () => onNavigate(4),
        ),
      ],
    );
  }
}

class _EmployeeWorkspaceLauncher extends StatefulWidget {
  const _EmployeeWorkspaceLauncher({required this.onNavigate});

  final ValueChanged<int> onNavigate;

  @override
  State<_EmployeeWorkspaceLauncher> createState() =>
      _EmployeeWorkspaceLauncherState();
}

class _EmployeeWorkspaceLauncherState
    extends State<_EmployeeWorkspaceLauncher> {
  bool _showAllTabs = false;

  static const _details = <(String, String, IconData)>[
    ('Home', 'Daily overview', Icons.home_outlined),
    ('Attendance', 'Punches and calendar', Icons.fact_check_outlined),
    ('Leave', 'Apply and check status', Icons.event_note_outlined),
    ('My work', 'Assigned service calls', Icons.assignment_outlined),
    ('Profile', 'Your account details', Icons.person_outline),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
            ? 5
            : constraints.maxWidth >= 560
            ? 3
            : 2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your workspace',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Jump straight to any part of the app',
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Overview')),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.apps_outlined),
                      label: Text('All tabs'),
                    ),
                  ],
                  selected: {_showAllTabs},
                  onSelectionChanged: (selection) =>
                      setState(() => _showAllTabs = selection.first),
                ),
              ],
            ),
            if (_showAllTabs) ...[
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _details.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  mainAxisExtent: 92,
                ),
                itemBuilder: (context, index) {
                  final (title, subtitle, icon) = _details[index];
                  return Material(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => widget.onNavigate(index),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Icon(
                              icon,
                              color: const Color(0xFF167D70),
                              size: 24,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.icon,
    required this.label,
    required this.stream,
    required this.value,
  });
  final IconData icon;
  final String label;
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final String Function(QuerySnapshot<Map<String, dynamic>>) value;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: stream,
        builder: (context, snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              snapshot.hasData ? value(snapshot.data!) : '—',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _AdminSelfAttendancePanel extends StatelessWidget {
  const _AdminSelfAttendancePanel({
    required this.user,
    required this.profile,
    required this.sessionId,
    required this.sessionReady,
    required this.sessionClaiming,
    required this.onRetry,
  });

  final User user;
  final Map<String, dynamic> profile;
  final String sessionId;
  final bool sessionReady;
  final bool sessionClaiming;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.fromLTRB(16, 10, 16, 2),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.location_on_outlined),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              sessionReady
                  ? 'Work location is active only between check-in and check-out.'
                  : 'Preparing secure attendance and location session…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (sessionReady)
            SizedBox(
              width: 150,
              child: _DailyPunchButton(
                user: user,
                sessionId: sessionId,
                employeeName:
                    profile['fullName']?.toString() ?? 'Administrator',
                employeeId: profile['employeeId']?.toString() ?? '',
                trackCalls: false,
              ),
            )
          else if (sessionClaiming)
            const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    ),
  );
}

class _DailyPunchButton extends StatefulWidget {
  const _DailyPunchButton({
    required this.user,
    required this.sessionId,
    required this.employeeName,
    required this.employeeId,
    this.trackCalls = true,
  });
  final User user;
  final String sessionId;
  final String employeeName;
  final String employeeId;
  final bool trackCalls;

  @override
  State<_DailyPunchButton> createState() => _DailyPunchButtonState();
}

class _DailyPunchButtonState extends State<_DailyPunchButton> {
  bool _busy = false;
  late String _statusDay;
  late Future<List<Map<String, dynamic>?>> _statusFuture;
  Timer? _statusRefreshTimer;

  @override
  void initState() {
    super.initState();
    _statusDay = indiaBusinessDateKey(DateTime.now());
    _statusFuture = _loadPrimaryPunches(_statusDay);
    _statusRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        final today = indiaBusinessDateKey(DateTime.now());
        setState(() {
          _statusDay = today;
          _statusFuture = _loadPrimaryPunches(today);
        });
      }
    });
  }

  Future<List<Map<String, dynamic>?>> _loadPrimaryPunches(String day) async {
    final store = const PrimaryDataStore();
    Future<Map<String, dynamic>?> read(String direction) async {
      try {
        final document = await store.getDocument(
          'attendance/${widget.user.uid}_${day}_$direction',
        );
        final data = document['data'];
        return data is Map ? Map<String, dynamic>.from(data) : null;
      } on FirebaseException catch (error) {
        if (error.code == 'not-found') return null;
        // During cutover, use the existing Firestore copy if MilesWeb is
        // temporarily unreachable. New online punches still try MySQL first.
        final cached = await FirebaseFirestore.instance
            .collection('attendance')
            .doc('${widget.user.uid}_${day}_$direction')
            .get()
            .timeout(const Duration(seconds: 8));
        if (cached.exists) return cached.data();
        rethrow;
      }
    }

    return Future.wait([read('in'), read('out')]);
  }

  Future<AttendanceWriteResult> _savePunch({
    required DocumentReference<Map<String, dynamic>> reference,
    required Map<String, dynamic> values,
    required String action,
    required String day,
    required DateTime capturedAt,
  }) async {
    final store = const PrimaryDataStore();
    try {
      final existingDocument = await store.getDocument(reference.path);
      final existingData = existingDocument['data'];
      if (existingData is Map && existingData['voided'] != true) {
        return AttendanceWriteResult.alreadyRecorded;
      }
    } on FirebaseException catch (error) {
      if (error.code != 'not-found') {
        // If MySQL is unreachable, retain the existing durable Firestore
        // offline queue and let the server mirror deliver it later.
        return recordEmployeeAttendance(reference, values);
      }
    }

    final eventId =
        '${widget.user.uid}_attendance_${day}_${action}_${capturedAt.millisecondsSinceEpoch}';
    final payload = <String, dynamic>{
      'userId': widget.user.uid,
      'eventType': action,
      'workDate': day,
      'capturedAt': Timestamp.fromDate(capturedAt),
      'authSessionId': widget.sessionId,
      'locationStatus': values['locationStatus'],
      'devicePlatform': values['devicePlatform'],
      'networkStatus': values['networkStatus'],
      if (values['locationCapturedAt'] is Timestamp)
        'locationCapturedAt': values['locationCapturedAt'],
      if (values['latitude'] is num) 'latitude': values['latitude'],
      if (values['longitude'] is num) 'longitude': values['longitude'],
      if (values['accuracyMeters'] is num)
        'accuracyMeters': values['accuracyMeters'],
    };
    try {
      final response = await store.submitEvent(
        eventId: eventId,
        type: action == 'checkIn'
            ? 'attendance_check_in'
            : 'attendance_check_out',
        occurredAt: capturedAt,
        payload: payload,
      );
      if (response['accepted'] != true) {
        throw StateError('MilesWeb did not confirm the attendance record.');
      }
      try {
        await recordEmployeeAttendance(reference, values);
      } catch (error) {
        // The primary record has already been committed. Keep the client
        // successful; this compatibility write is only for old live screens.
        debugPrint('Attendance compatibility mirror failed: $error');
      }
      return AttendanceWriteResult.recorded;
    } on FirebaseException catch (error) {
      if (error.code == 'already-exists') {
        return AttendanceWriteResult.alreadyRecorded;
      }
      return recordEmployeeAttendance(reference, values);
    }
  }

  Future<void> _punch(String action, String day) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final locationPolicyFuture = FirebaseFirestore.instance
          .collection('appSettings')
          .doc('organization')
          .get()
          .timeout(const Duration(seconds: 2))
          .then(
            (snapshot) => LocationPolicySettings.fromMap(
              Map<String, Object?>.from(snapshot.data() ?? const {}),
            ),
          )
          .catchError((Object _) => const LocationPolicySettings());
      Position? position;
      DateTime? locationCapturedAt;
      String? locationCaptureNotice;
      try {
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.deniedForever) {
          locationCaptureNotice = ' This punch has no location because location access is blocked in Android settings.';
        } else if (permission == LocationPermission.denied) {
          locationCaptureNotice = ' This punch has no location because location permission was denied.';
        } else if (!await Geolocator.isLocationServiceEnabled()) {
          locationCaptureNotice = ' This punch has no location because device location is turned off.';
        } else {
          position = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 8),
            ),
          );
          final capturedAt = position.timestamp.toUtc();
          final rejection = locationFixRejection(
            latitude: position.latitude,
            longitude: position.longitude,
            accuracyMeters: position.accuracy,
            capturedAt: capturedAt,
            now: DateTime.now().toUtc(),
            settings: await locationPolicyFuture,
          );
          if (rejection == null) {
            locationCapturedAt = capturedAt;
          } else {
            position = null;
            locationCaptureNotice = action == 'checkIn'
                ? ' A fresh location fix was unavailable; tracking will retry during the shift.'
                : ' A fresh location fix was unavailable for this punch.';
          }
        }
      } catch (_) {
        locationCaptureNotice = action == 'checkIn'
            ? ' The location fix timed out or was unavailable; tracking will retry during the shift.'
            : ' The location fix timed out or was unavailable for this punch.';
      }
      if (indiaBusinessDateKey(DateTime.now()) != day) {
        throw StateError('The work date changed. Tap again for the new day.');
      }
      final db = FirebaseFirestore.instance;
      final uid = widget.user.uid;
      final direction = action == 'checkIn' ? 'in' : 'out';
      final reference = db
          .collection('attendance')
          .doc('${uid}_${day}_$direction');
      var networkStatus = 'unknown';
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          networkStatus =
              await const MethodChannel('in.echelbee.fsm/monitoring')
                  .invokeMethod<String>('networkStatus') ??
              'unknown';
        } on PlatformException {
          networkStatus = 'unknown';
        }
      }
      final punchCapturedAt = DateTime.now().toUtc();
      final attendanceValues = <String, dynamic>{
        'userId': uid,
        'eventType': action,
        'workDate': day,
        'eventAt': networkStatus == 'offline'
            ? Timestamp.fromDate(punchCapturedAt)
            : FieldValue.serverTimestamp(),
        'capturedAt': Timestamp.fromDate(punchCapturedAt),
        'authSessionId': widget.sessionId,
        if (locationCapturedAt != null)
          'locationCapturedAt': Timestamp.fromDate(locationCapturedAt),
        'createdAt': FieldValue.serverTimestamp(),
        'locationStatus': position == null ? 'unavailable' : 'captured',
        'devicePlatform': defaultTargetPlatform.name,
        'networkStatus': networkStatus,
        if (position != null) ...{
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracyMeters': position.accuracy,
        },
      };
      final writeResult = await _savePunch(
        reference: reference,
        values: attendanceValues,
        action: action,
        day: day,
        capturedAt: punchCapturedAt,
      );
      final saved = writeResult != AttendanceWriteResult.alreadyRecorded;
      if (mounted) {
        setState(() => _statusFuture = _loadPrimaryPunches(day));
      }
      if (saved && position != null && locationCapturedAt != null) {
        final sessionId = '${uid}_$day';
        final locationRecord = <String, dynamic>{
          'userId': uid,
          'authSessionId': widget.sessionId,
          'employeeName': widget.employeeName,
          'employeeId': widget.employeeId,
          'workDate': day,
          'attendanceSessionId': sessionId,
          'source': action == 'checkIn'
              ? 'attendance_check_in'
              : 'attendance_check_out',
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracyMeters': position.accuracy,
          'capturedAt': Timestamp.fromDate(locationCapturedAt),
          'serverSyncedAt': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'fetchStatus': 'success',
          'eventId':
              '${uid}_punch_${day}_${action}_${punchCapturedAt.millisecondsSinceEpoch}',
          'locationChangeStatus': 'unknown',
          'locationChanged': null,
          'distanceFromPreviousMeters': null,
          'devicePlatform': defaultTargetPlatform.name,
          'networkStatus': writeResult == AttendanceWriteResult.queuedOffline
              ? 'offline'
              : networkStatus,
          'locationServicesEnabled': true,
          'trackingStatus': action == 'checkIn' ? 'active' : 'stopped',
          'syncStatus':
              writeResult == AttendanceWriteResult.queuedOffline ||
                  networkStatus == 'offline'
              ? 'pending'
              : 'synced',
        };
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          try {
            await const MethodChannel('in.echelbee.fsm/monitoring')
                .invokeMethod<bool>('queuePunchLocation', {
                  'uid': uid,
                  'values': {
                    for (final entry in locationRecord.entries)
                      if (entry.value is! FieldValue)
                        entry.key: entry.value is Timestamp
                            ? (entry.value as Timestamp).millisecondsSinceEpoch
                            : entry.value,
                  },
                });
          } on PlatformException {
            // The accepted attendance record also carries the fix for server reconciliation.
          }
        }
      }
      String? trackingStartFailure;
      if (saved &&
          action == 'checkIn' &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        try {
          final monitoringState =
              await const MethodChannel('in.echelbee.fsm/monitoring')
                  .invokeMapMethod<String, dynamic>('startWorkMonitoring', {
                    'uid': uid,
                    'employeeName': widget.employeeName,
                    'sessionId': widget.sessionId,
                    'punchInitiated': true,
                    'monitorCalls': widget.trackCalls,
                  });
          if (monitoringState?['started'] != true) {
            trackingStartFailure =
                monitoringState?['reason'] as String? ??
                'work_monitoring_unavailable';
          }
          await db.collection('monitoringPreferences').doc(uid).set({
            'userId': uid,
            'locationEnabled': monitoringState?['started'] == true,
            'callsEnabled':
                widget.trackCalls &&
                monitoringState?['started'] == true &&
                monitoringState?['calls'] == true &&
                monitoringState?['numbers'] == true,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        } on PlatformException {
          // The attendance punch remains valid even if service restart fails.
        } on FirebaseException catch (error) {
          debugPrint('Could not mirror monitoring preference: $error');
        }
      }
      // The Android service observes the server-backed checkout. It decides
      // whether to stop immediately or honor an exception that an admin
      // enabled before checkout; logout/session revocation still stops it.
      if (mounted) {
        final punchMessage = !saved
            ? 'This punch has already been recorded.'
            : writeResult == AttendanceWriteResult.queuedOffline ||
                  networkStatus == 'offline'
            ? '${action == 'checkIn' ? 'Check-in' : 'Check-out'} saved on this device and will sync when internet returns.'
            : action == 'checkIn'
            ? 'Check-in recorded.'
            : 'Check-out recorded.';
        final trackingMessage = switch (trackingStartFailure) {
          'background_location_permission_missing' =>
            ' Work location needs “Allow all the time” in Android settings.',
          'notification_permission_missing' =>
            ' Allow notifications so Android can show the active-work notice.',
          'location_permission_missing' =>
            ' Allow location access in Android settings.',
          null => '',
          _ => ' Work location service did not start. Check Android settings.',
        };
        final locationMessage = trackingStartFailure == null
            ? locationCaptureNotice ?? ''
            : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$punchMessage$trackingMessage$locationMessage'),
            action: trackingStartFailure == null
                ? null
                : SnackBarAction(
                    label: 'Settings',
                    onPressed: () => unawaited(Geolocator.openAppSettings()),
                  ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FirebaseException
                  ? firestoreActionError(error, 'Recording attendance')
                  : error is StateError
                  ? error.message
                  : 'Attendance could not be recorded (${error.runtimeType}). Check your connection and retry.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _statusRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final day = indiaBusinessDateKey(DateTime.now());
    if (_statusDay != day) {
      _statusDay = day;
      _statusFuture = _loadPrimaryPunches(day);
    }
    return FutureBuilder<List<Map<String, dynamic>?>>(
      future: _statusFuture,
      builder: (context, snapshot) {
        final records = snapshot.data ?? const [];
        final checkedIn =
            records[0]?['eventType'] == 'checkIn' &&
            records[0]?['voided'] != true;
        final checkedOut =
            records[1]?['eventType'] == 'checkOut' &&
            records[1]?['voided'] != true;
        return FilledButton.icon(
          onPressed:
              _busy ||
                  snapshot.connectionState != ConnectionState.done ||
                  !snapshot.hasData ||
                  checkedOut
              ? null
              : () => _punch(checkedIn ? 'checkOut' : 'checkIn', day),
          icon: Icon(checkedIn ? Icons.logout : Icons.login),
          label: Text(
            _busy
                ? 'Recording attendance...'
                : snapshot.hasError
                ? 'Attendance unavailable · retrying'
                : snapshot.connectionState != ConnectionState.done
                ? 'Checking attendance...'
                : checkedOut
                ? 'Day complete'
                : checkedIn
                ? 'Check out'
                : 'Mark attendance',
          ),
        );
      },
    );
  }
}

class AttendanceTab extends StatefulWidget {
  const AttendanceTab({
    super.key,
    required this.user,
    required this.employeeName,
    required this.profile,
    required this.sessionId,
  });
  final User user;
  final String employeeName;
  final Map<String, dynamic> profile;
  final String sessionId;

  @override
  State<AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends State<AttendanceTab> {
  @override
  Widget build(BuildContext context) {
    final today = indiaBusinessDateKey(DateTime.now());
    final events = FirebaseFirestore.instance
        .collection('attendance')
        .where('userId', isEqualTo: widget.user.uid)
        .where('workDate', isEqualTo: today)
        .snapshots();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: events,
      builder: (context, snapshot) {
        final docs = [...?snapshot.data?.docs]
            .where((doc) => doc.data()['voided'] != true)
            .toList();
        final checkedIn = docs.any(
          (doc) => doc.data()['eventType'] == 'checkIn',
        );
        final checkedOut = docs.any(
          (doc) => doc.data()['eventType'] == 'checkOut',
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            const _SectionTitle(
              title: 'Attendance',
              subtitle: 'Your check-in and check-out for today',
            ),
            const SizedBox(height: 10),
            _AttendanceScheduleCard(
              checkInAt: docs
                  .where((doc) => doc.data()['eventType'] == 'checkIn')
                  .map((doc) => doc.data()['eventAt'])
                  .whereType<Timestamp>()
                  .firstOrNull
                  ?.toDate(),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .secondaryContainer,
                          child: Icon(
                            Icons.today_outlined,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _friendlyDate(DateTime.now()),
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    if (snapshot.hasError)
                      const Text(
                        'Attendance couldn’t be loaded. Check your connection or account access.',
                      )
                    else if (!checkedIn)
                      Text(
                        'No check-in recorded yet.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else ...[
                      _AttendanceStatusRow(
                        icon: Icons.login,
                        title: 'Checked in',
                        time: _eventTime(
                          docs
                              .firstWhere(
                                (d) => d.data()['eventType'] == 'checkIn',
                              )
                              .data()['eventAt'],
                        ),
                      ),
                      if (checkedOut)
                        _AttendanceStatusRow(
                          icon: Icons.logout,
                          title: 'Checked out',
                          time: _eventTime(
                            docs
                                .firstWhere(
                                  (d) => d.data()['eventType'] == 'checkOut',
                                )
                                .data()['eventAt'],
                          ),
                        ),
                    ],
                    const SizedBox(height: 20),
                    _DailyPunchButton(
                      user: widget.user,
                      sessionId: widget.sessionId,
                      employeeName: widget.employeeName,
                      employeeId: widget.profile['employeeId'] as String? ?? '',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _PastAttendanceRequestForm(
              user: widget.user,
              employeeName: widget.employeeName,
              joiningDate: employeeJoiningDate(widget.profile),
            ),
            const SizedBox(height: 12),
            _AttendanceClearRequestForm(
              user: widget.user,
              employeeName: widget.employeeName,
            ),
          ],
        );
      },
    );
  }
}

class _AttendanceScheduleCard extends StatefulWidget {
  const _AttendanceScheduleCard({required this.checkInAt});

  final DateTime? checkInAt;

  @override
  State<_AttendanceScheduleCard> createState() =>
      _AttendanceScheduleCardState();
}

class _AttendanceScheduleCardState extends State<_AttendanceScheduleCard> {
  late DateTime _now;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _now = indiaBusinessTime(DateTime.now());
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = indiaBusinessTime(DateTime.now()));
    });
  }

  @override
  void didUpdateWidget(covariant _AttendanceScheduleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _now = indiaBusinessTime(DateTime.now());
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('appSettings')
          .doc('organization')
          .snapshots(),
      builder: (context, settingsSnapshot) {
        final graceMinutes =
            ((settingsSnapshot.data?.data()?['lateArrivalGraceMinutes']
                        as num?) ??
                    0)
                .toInt();
        final isSunday = _now.weekday == DateTime.sunday;
        final isSaturday = _now.weekday == DateTime.saturday;
        final config = settingsSnapshot.data?.data() ?? {};
        final start =
            config['workStartMinute'] as int? ?? standardWorkStartMinute;
        final end =
            (isSaturday ? config['saturdayEndMinute'] : config['workEndMinute'])
                as int? ??
            (isSaturday ? saturdayFullDayCutoffMinute : weekdayWorkEndMinute);
        final schedule = isSunday
            ? 'Sunday · Weekly off'
            : isSaturday
            ? 'Saturday · ${formatWorkMinute(start)}–${formatWorkMinute(end)}'
            : 'Monday–Friday · ${formatWorkMinute(start)}–${formatWorkMinute(end)}';
        // _now is already shifted for display; the classifier accepts an
        // actual instant and applies IST itself.
        final punchTime = widget.checkInAt ?? DateTime.now();
        final late =
            !isSunday &&
            isLateArrival(
              punchTime,
              graceMinutes: graceMinutes,
              startMinute: start,
            );
        final date =
            '${_now.day.toString().padLeft(2, '0')}/'
            '${_now.month.toString().padLeft(2, '0')}/${_now.year}';
        final time =
            '${_now.hour.toString().padLeft(2, '0')}:'
            '${_now.minute.toString().padLeft(2, '0')} IST';
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.schedule_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        schedule,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (!isSunday)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          widget.checkInAt == null
                              ? (late ? 'Late if punched now' : 'On time')
                              : (late ? 'Late arrival' : 'On time'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '$date · $time',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PastAttendanceRequestForm extends StatefulWidget {
  const _PastAttendanceRequestForm({
    required this.user,
    required this.employeeName,
    required this.joiningDate,
  });
  final User user;
  final String employeeName;
  final DateTime? joiningDate;

  @override
  State<_PastAttendanceRequestForm> createState() =>
      _PastAttendanceRequestFormState();
}

class _PastAttendanceRequestFormState
    extends State<_PastAttendanceRequestForm> {
  final _reason = TextEditingController();
  late DateTime _date;
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  String _eventType = 'checkIn';
  bool _busy = false;
  String? _message;

  DateTime get _firstAllowedDate {
    final joining = widget.joiningDate;
    return joining == null
        ? DateTime(2020)
        : DateTime(joining.year, joining.month, joining.day);
  }

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    final yesterday = _today.subtract(const Duration(days: 1));
    _date = yesterday.isBefore(_firstAllowedDate) ? _today : yesterday;
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final firstDate = _firstAllowedDate;
    final lastDate = _today;
    if (firstDate.isAfter(lastDate)) {
      setState(
        () => _message =
            'Past attendance is unavailable before your date of joining.',
      );
      return;
    }
    final initialDate = _date.isBefore(firstDate)
        ? firstDate
        : _date.isAfter(lastDate)
        ? lastDate
        : _date;
    final selected = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (selected != null) setState(() => _date = selected);
  }

  Future<void> _chooseTime() async {
    final selected = await showTimePicker(context: context, initialTime: _time);
    if (selected != null) setState(() => _time = selected);
  }

  Future<void> _submit() async {
    if (_reason.text.trim().length < 3) {
      setState(() => _message = 'Add a short reason for the correction.');
      return;
    }
    if (!employeeAttendanceDateAllowed(_date, widget.joiningDate)) {
      setState(
        () => _message =
            'Past attendance cannot be requested before your date of joining.',
      );
      return;
    }
    final eventTime = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    if (!eventTime.isBefore(DateTime.now())) {
      setState(() => _message = 'Choose a past date and time.');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await FirebaseFirestore.instance
          .collection('attendanceChangeRequests')
          .add({
            'requestType': 'add',
            'userId': widget.user.uid,
            'employeeName': widget.employeeName,
            'workDate': indiaBusinessDateKey(_date),
            'eventType': _eventType,
            'requestedEventAt': Timestamp.fromDate(eventTime),
            'reason': _reason.text.trim(),
            'status': 'pending',
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
      _reason.clear();
      if (mounted) {
        setState(() => _message = 'Request sent to Admin for approval.');
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(
          () => _message = firestoreActionError(
            error,
            'The past attendance request',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final requests = FirebaseFirestore.instance
        .collection('attendanceChangeRequests')
        .where('userId', isEqualTo: widget.user.uid)
        .snapshots();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Request a past attendance entry',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Admin approval is required before it appears in your attendance.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _DateButton(
                    label: 'Past date',
                    value: _shortDate(_date),
                    onTap: _chooseDate,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _chooseTime,
                    icon: const Icon(Icons.schedule),
                    label: Text(_time.format(context)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _eventType,
              decoration: const InputDecoration(labelText: 'Attendance entry'),
              items: const [
                DropdownMenuItem(value: 'checkIn', child: Text('Check-in')),
                DropdownMenuItem(value: 'checkOut', child: Text('Check-out')),
              ],
              onChanged: (value) =>
                  setState(() => _eventType = value ?? 'checkIn'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(
                _message!,
                style: TextStyle(
                  color: _message!.contains('sent')
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Sending…' : 'Send for approval'),
              ),
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: requests,
              builder: (context, snapshot) {
                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return const SizedBox.shrink();
                }
                final docs = [...snapshot.data!.docs]
                  ..sort(
                    (a, b) =>
                        _timestamp(b.data()['createdAt'])
                            .compareTo(_timestamp(a.data()['createdAt'])),
                  );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 14),
                    Text(
                      'Recent requests',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    ...docs.take(4).map((doc) {
                      final data = doc.data();
                      final eventAt = data['requestedEventAt'];
                      final time = eventAt is Timestamp
                          ? _eventTime(eventAt)
                          : '—';
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${data['workDate']} · ${data['eventType'] == 'checkIn' ? 'Check-in' : 'Check-out'}',
                        ),
                        subtitle: Text('$time · ${data['reason'] ?? ''}'),
                        trailing: Text(
                          '${data['status'] ?? 'pending'}'.toUpperCase(),
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AttendanceClearRequestForm extends StatefulWidget {
  const _AttendanceClearRequestForm({
    required this.user,
    required this.employeeName,
  });
  final User user;
  final String employeeName;

  @override
  State<_AttendanceClearRequestForm> createState() =>
      _AttendanceClearRequestFormState();
}

class _AttendanceClearRequestFormState
    extends State<_AttendanceClearRequestForm> {
  final _reason = TextEditingController();
  DateTime _date = DateTime.now();
  String _eventType = 'checkIn';
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_reason.text.trim().length < 3) {
      setState(() => _message = 'Add a short reason for the request.');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await FirebaseFirestore.instance
          .collection('attendanceChangeRequests')
          .add({
            'requestType': 'clear',
            'userId': widget.user.uid,
            'employeeName': widget.employeeName,
            'workDate': indiaBusinessDateKey(_date),
            'eventType': _eventType,
            'reason': _reason.text.trim(),
            'status': 'pending',
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
      _reason.clear();
      if (mounted) setState(() => _message = 'Clear request sent to Admin.');
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(
          () => _message = firestoreActionError(
            error,
            'The punch correction request',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final requests = FirebaseFirestore.instance
        .collection('attendanceChangeRequests')
        .where('userId', isEqualTo: widget.user.uid)
        .snapshots();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Request an attendance punch correction',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ask Admin to clear an accidental check-in or check-out. The original record is retained for audit.',
            ),
            const SizedBox(height: 12),
            _DateButton(
              label: 'Attendance date',
              value: _shortDate(_date),
              onTap: _chooseDate,
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _eventType,
              decoration: const InputDecoration(labelText: 'Punch to clear'),
              items: const [
                DropdownMenuItem(value: 'checkIn', child: Text('Check-in')),
                DropdownMenuItem(value: 'checkOut', child: Text('Check-out')),
              ],
              onChanged: (value) =>
                  setState(() => _eventType = value ?? _eventType),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _reason,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(
                _message!,
                style: TextStyle(
                  color: _message!.contains('sent')
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Sending…' : 'Request Admin review'),
              ),
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: requests,
              builder: (context, snapshot) {
                final docs =
                    snapshot.data?.docs
                        .where((d) => d.data()['requestType'] == 'clear')
                        .toList() ??
                    const [];
                if (docs.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    ...docs
                        .take(3)
                        .map(
                          (doc) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${doc.data()['workDate']} · ${doc.data()['eventType'] == 'checkIn' ? 'Check-in' : 'Check-out'}',
                            ),
                            subtitle: Text(
                              doc.data()['reason'] as String? ?? '',
                            ),
                            trailing: Text(
                              '${doc.data()['status'] ?? 'pending'}'
                                  .toUpperCase(),
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AttendanceStatusRow extends StatelessWidget {
  const _AttendanceStatusRow({
    required this.icon,
    required this.title,
    required this.time,
  });
  final IconData icon;
  final String title;
  final String time;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
          ),
        ),
        Text(
          time,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    ),
  );
}

class LeaveTab extends StatefulWidget {
  const LeaveTab({super.key, required this.user, required this.profile});
  final User user;
  final Map<String, dynamic> profile;

  @override
  State<LeaveTab> createState() => _LeaveTabState();
}

class _LeaveTabState extends State<LeaveTab> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  String _leaveType = 'Casual Leave';
  String _leavePortion = 'full';
  DateTime _start = DateTime.now().add(const Duration(days: 1));
  DateTime _end = DateTime.now().add(const Duration(days: 1));
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final joining = employeeJoiningDate(widget.profile) ?? DateTime(2000);
    if (!start && _leavePortion != 'full') return;
    final requested = start ? _start : _end;
    final initial = requested.isBefore(joining) ? joining : requested;
    final value = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: joining,
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (value == null) return;
    setState(() {
      if (start) {
        _start = value;
        if (_leavePortion != 'full' || _end.isBefore(_start)) _end = _start;
      } else {
        _end = value;
      }
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) return;
    final joining = employeeJoiningDate(widget.profile);
    if (joining != null && _start.isBefore(joining)) {
      setState(
        () =>
            _message = 'Leave cannot be requested before your date of joining.',
      );
      return;
    }
    if (_end.isBefore(_start)) {
      setState(
        () => _message = 'The end date must be on or after the start date.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (_leaveType == 'Special Paid Leave') {
        final settings = await FirebaseFirestore.instance
            .collection('appSettings')
            .doc('organization')
            .get()
            .timeout(const Duration(seconds: 10));
        if (settings.data()?['specialLeaveEnabled'] == false) {
          if (mounted) {
            setState(
              () => _message =
                  'Special paid leave is not available. Contact Admin.',
            );
          }
          return;
        }
      }
      final requestId =
          '${widget.user.uid}_leave_${DateTime.now().microsecondsSinceEpoch}_${math.Random.secure().nextInt(1 << 32).toRadixString(16)}';
      final request = FirebaseFirestore.instance
          .collection('leaveRequests')
          .doc(requestId);
      final requestValues = <String, dynamic>{
        'userId': widget.user.uid,
        'employeeName': widget.profile['fullName'] ?? '',
        'employeeId': widget.profile['employeeId'] ?? '',
        'leaveType': _leaveType,
        'leavePortion': _leavePortion,
        'startDate': _dateKey(_start),
        'endDate': _dateKey(_end),
        'reason': _reason.text.trim(),
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      };
      var queuedOffline = false;
      var savedInPrimary = false;
      final capturedAt = DateTime.now().toUtc();
      final primaryValues = <String, dynamic>{
        ...requestValues,
        'createdAt': Timestamp.fromDate(capturedAt),
        'updatedAt': Timestamp.fromDate(capturedAt),
      };
      try {
        final response = await const PrimaryDataStore().submitEvent(
          eventId: requestId,
          type: 'leave_request',
          occurredAt: capturedAt,
          payload: primaryValues,
        );
        savedInPrimary = response['accepted'] == true;
        if (!savedInPrimary) {
          throw StateError(
            'The primary database did not confirm this request.',
          );
        }
      } on FirebaseException catch (error) {
        if (!{
          'unavailable',
          'deadline-exceeded',
          'network-request-failed',
        }.contains(error.code)) {
          rethrow;
        }
      }
      if (savedInPrimary) {
        try {
          await request.set(requestValues).timeout(const Duration(seconds: 4));
        } catch (error) {
          // MySQL has confirmed the request. The Firestore copy is retained
          // temporarily for older screens and is best-effort during cutover.
          debugPrint('Leave compatibility mirror failed: $error');
        }
      } else {
        final pendingWrite = request.set(requestValues);
        unawaited(
          pendingWrite.then<void>(
            (_) {},
            onError: (Object _, StackTrace __) {},
          ),
        );
        try {
          await pendingWrite.timeout(const Duration(seconds: 8));
        } on TimeoutException {
          queuedOffline = await _leaveRequestIsQueued(request, requestValues);
          if (!queuedOffline) rethrow;
        } on FirebaseException catch (error) {
          if (!{
            'unavailable',
            'deadline-exceeded',
            'network-request-failed',
          }.contains(error.code)) {
            rethrow;
          }
          queuedOffline = await _leaveRequestIsQueued(request, requestValues);
          if (!queuedOffline) rethrow;
        }
      }
      _reason.clear();
      if (mounted) {
        setState(
          () => _message = queuedOffline
              ? 'Leave request saved on this device and will sync when internet returns. Check its status after reconnecting.'
              : 'Leave request sent for review.',
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(
          () => _message = firestoreActionError(
            error,
            'Sending the leave request',
          ),
        );
      }
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _message = 'The request timed out before it could be confirmed. Check your connection and try again.',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _message =
              'Leave request could not be confirmed (${error.runtimeType}). Check your connection and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _leaveRequestIsQueued(
    DocumentReference<Map<String, dynamic>> request,
    Map<String, dynamic> expected,
  ) async {
    try {
      final local = await request
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(seconds: 2));
      final data = local.data();
      return data != null &&
          data['userId'] == expected['userId'] &&
          data['startDate'] == expected['startDate'] &&
          data['endDate'] == expected['endDate'] &&
          data['status'] == 'pending';
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final requests = const PrimaryDataStore().watchQuery(
      collectionPath: 'leaveRequests',
      filters: [
        {'field': 'userId', 'operator': '==', 'value': widget.user.uid},
      ],
      orderBy: 'createdAt',
      descending: true,
      limit: 250,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        const _SectionTitle(
          title: 'Leave',
          subtitle: 'Request time off and follow its status',
        ),
        const SizedBox(height: 14),
        _AnnualLeaveDefaults(userId: widget.user.uid, profile: widget.profile),
        const SizedBox(height: 14),
        Card(
          child: ListTile(
            leading: const CircleAvatar(
              child: Icon(Icons.calendar_month_outlined),
            ),
            title: const Text('Leave and holiday calendar'),
            subtitle: const Text('View approved leave days and holidays'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    EmployeeHolidayCalendarPage(userId: widget.user.uid),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'New leave request',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: _leavePortion,
                    decoration: const InputDecoration(labelText: 'Duration'),
                    items: const [
                      DropdownMenuItem(value: 'full', child: Text('Full day')),
                      DropdownMenuItem(
                        value: 'first_half',
                        child: Text('First half'),
                      ),
                      DropdownMenuItem(
                        value: 'second_half',
                        child: Text('Second half'),
                      ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                            _leavePortion = value ?? 'full';
                            if (_leavePortion != 'full') _end = _start;
                          }),
                  ),
                  const SizedBox(height: 12),
                  StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('appSettings')
                        .doc('organization')
                        .snapshots(),
                    builder: (context, settingsSnapshot) {
                      final specialEnabled =
                          !settingsSnapshot.hasError &&
                          settingsSnapshot.data
                                  ?.data()?['specialLeaveEnabled'] !=
                              false;
                      final types = <String>[
                        'Casual Leave',
                        'Sick Leave',
                        'Annual Leave',
                        'Unpaid Leave',
                        if (specialEnabled) 'Special Paid Leave',
                      ];
                      if (!types.contains(_leaveType)) _leaveType = types.first;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (settingsSnapshot.hasError)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 8),
                              child: _InfoStrip(
                                text: 'Leave settings could not be loaded. Special paid leave is hidden until the connection is restored.',
                              ),
                            ),
                          DropdownButtonFormField<String>(
                            initialValue: _leaveType,
                            decoration: const InputDecoration(
                              labelText: 'Leave type',
                              prefixIcon: Icon(Icons.category_outlined),
                            ),
                            items: types
                                .map(
                                  (value) => DropdownMenuItem(
                                    value: value,
                                    child: Text(value),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) => setState(
                              () => _leaveType = value ?? _leaveType,
                            ),
                          ),
                          if (_leaveType == 'Special Paid Leave')
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                'Special leave is paid only after Admin approval.',
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _DateButton(
                          label: 'From',
                          value: _shortDate(_start),
                          onTap: () => _pickDate(start: true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _DateButton(
                          label: 'To',
                          value: _shortDate(_end),
                          onTap: () => _pickDate(start: false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _reason,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Reason',
                      alignLabelWithHint: true,
                      prefixIcon: Icon(Icons.notes_outlined),
                    ),
                    validator: (value) =>
                        (value == null || value.trim().length < 3)
                        ? 'Add a short reason.'
                        : null,
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _message!,
                      style: TextStyle(
                        color:
                            (_message!.contains('sent') ||
                                _message!.contains('saved'))
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _submit,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_outlined),
                      label: Text(_busy ? 'Sending…' : 'Submit request'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        const _SectionTitle(
          title: 'Your requests',
          subtitle: 'Only you and authorized administrators can view these',
        ),
        const SizedBox(height: 8),
        StreamBuilder<List<Map<String, dynamic>>>(
          stream: requests,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              final error = snapshot.error;
              return _InfoStrip(
                text: error is FirebaseException
                    ? firestoreActionError(error, 'Loading leave requests')
                    : 'Leave requests could not be loaded (${error?.runtimeType ?? 'unknown error'}). Check your connection and retry.',
              );
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final docs = [...snapshot.data!];
            docs.sort(
              (a, b) =>
                  _timestamp(b['data']?['createdAt'])
                      .compareTo(_timestamp(a['data']?['createdAt'])),
            );
            if (docs.isEmpty) {
              return const _EmptyState(
                icon: Icons.event_note_outlined,
                title: 'No requests yet',
                subtitle: 'Your submitted requests will appear here.',
              );
            }
            return Column(
              children: docs
                  .map(
                    (doc) => _LeaveRequestCard(
                      requestId: doc['id'] as String? ?? '',
                      data: Map<String, dynamic>.from(
                        (doc['data'] as Map?) ?? const {},
                      ),
                      employeeUid: widget.user.uid,
                    ),
                  )
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}

class _LeaveRequestCard extends StatelessWidget {
  const _LeaveRequestCard({
    required this.requestId,
    required this.data,
    required this.employeeUid,
  });
  final String requestId;
  final Map<String, dynamic> data;
  final String employeeUid;

  @override
  Widget build(BuildContext context) {
    final status = (data['status'] as String? ?? 'pending').toLowerCase();
    final color = status == 'approved'
        ? Theme.of(context).colorScheme.primary
        : status == 'rejected'
        ? const Color(0xFFB64545)
        : const Color(0xFF9A7126);
    final canCancel = status == 'pending' || status == 'approved';
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: color.withValues(alpha: .1),
              child: Icon(Icons.event_note_outlined, color: color),
            ),
            title: Text(
              data['leaveType'] as String? ?? 'Leave request',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              '${data['startDate'] ?? '—'} to ${data['endDate'] ?? '—'}\n${data['reason'] ?? ''}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              status.toUpperCase(),
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w800,
                fontSize: 11,
              ),
            ),
            isThreeLine: true,
          ),
          if (canCancel)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Cancel this leave?'),
                      content: const Text(
                        'The leave will be marked as cancelled and removed from your approved leave calendar.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Keep leave'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Cancel leave'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true) return;
                  try {
                    await callFsmBackend('reviewLeaveRequest', {
                      'id': requestId,
                      'status': 'cancelled',
                      'reason': 'Employee cancelled leave',
                    });
                  } on FirebaseException catch (error) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            firestoreActionError(
                              error,
                              'Cancelling this leave',
                            ),
                          ),
                        ),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.event_busy_outlined),
                label: const Text('Cancel leave'),
              ),
            ),
        ],
      ),
    );
  }
}

class ServiceCallsTab extends StatelessWidget {
  const ServiceCallsTab({super.key, required this.user});
  final User user;

  @override
  Widget build(BuildContext context) => EmployeeFieldWorkPage(user: user);
}

class ProfileTab extends StatelessWidget {
  const ProfileTab({
    super.key,
    required this.profile,
    required this.user,
    required this.onSignOut,
  });
  final Map<String, dynamic> profile;
  final User user;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
    children: [
      const _SectionTitle(
        title: 'My profile',
        subtitle: 'Your employee account details',
      ),
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              CircleAvatar(
                radius: 34,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                child: Text(
                  _initials(profile['fullName'] as String?),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                profile['fullName'] as String? ?? 'Employee',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                profile['designation'] as String? ?? 'Field team',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              _ProfileRow(
                label: 'Employee ID',
                value: profile['employeeId'] as String? ?? '—',
              ),
              _ProfileRow(
                label: 'Username',
                value: profile['username'] as String? ?? '—',
              ),
              _ProfileRow(
                label: 'Email',
                value: (profile['email'] as String?)?.isNotEmpty == true
                    ? profile['email'] as String
                    : 'Not provided',
              ),
              _ProfileRow(
                label: 'Mobile',
                value: profile['mobileNumber'] as String? ?? '—',
              ),
              _ProfileRow(
                label: 'Department',
                value: profile['department'] as String? ?? '—',
              ),
              _ProfileRow(label: 'Account', value: 'Active'),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      OutlinedButton.icon(
        onPressed: onSignOut,
        icon: const Icon(Icons.logout_rounded),
        label: const Text('Sign out'),
      ),
      const SizedBox(height: 14),
      _ChangePasswordCard(user: user),
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          profile['role'] == 'employee')
        Card(
          child: ListTile(
            leading: const Icon(Icons.settings_suggest_outlined),
            title: const Text('Background access setup'),
            subtitle: const Text(
              'Check permissions, battery and background data.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showBackgroundAccessSetup(context),
          ),
        ),
      const SizedBox(height: 14),
      Card(
        child: ListTile(
          leading: Icon(
            Icons.receipt_long_outlined,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: const Text('My payslips'),
          subtitle: const Text('Download finalized monthly payslips.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => EmployeePayslipsPage(userId: user.uid),
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Card(
        child: ListTile(
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Attendance calendar'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => AttendanceWorkflowPage(userId: user.uid),
            ),
          ),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.receipt_outlined),
          title: const Text('My deductions'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const EmployeeDeductionsPage(),
            ),
          ),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.print_outlined),
          title: const Text('Machines and counter collection'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const MachineLifecyclePage(administrator: false),
            ),
          ),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('Notifications'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => NotificationsPage(userId: user.uid),
            ),
          ),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.question_answer_outlined),
          title: const Text('My payroll queries'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const PayrollClarificationCenter(),
            ),
          ),
        ),
      ),
      const _InfoStrip(
        text: 'Profile changes and salary details are managed by an authorized administrator.',
      ),
    ],
  );
}

class _AnnualLeaveDefaults extends StatelessWidget {
  const _AnnualLeaveDefaults({required this.userId, required this.profile});
  final String userId;
  final Map<String, dynamic> profile;

  @override
  Widget build(BuildContext context) {
    final db = FirebaseFirestore.instance;
    final now = indiaBusinessTime(DateTime.now());
    final period =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: db.collection('appSettings').doc('organization').snapshots(),
      builder: (context, settingsSnapshot) {
        final settings =
            settingsSnapshot.data?.data() ?? const <String, dynamic>{};
        final rawAccrual = settings['monthlyLeaveAccrual'];
        final rawAnnual = settings['annualLeaveEntitlements'];
        final rawCarry = settings['leaveCarryForwardCaps'];
        final joined = employeeJoiningDate(profile) ?? DateTime(now.year, 1, 1);
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: db
              .collection('leaveRequests')
              .where('userId', isEqualTo: userId)
              .snapshots(),
          builder: (context, leaveSnapshot) =>
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: db
                    .collection('holidays')
                    .where('isDeleted', isEqualTo: false)
                    .snapshots(),
                builder: (context, holidaySnapshot) =>
                    StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: db
                          .collection('lateArrivalPenaltyLedger')
                          .where('userId', isEqualTo: userId)
                          .where('period', isLessThanOrEqualTo: period)
                          .snapshots(),
                      builder: (context, penaltySnapshot) {
                        final isLoading =
                            !settingsSnapshot.hasData ||
                            !leaveSnapshot.hasData ||
                            !holidaySnapshot.hasData ||
                            !penaltySnapshot.hasData;
                        if (isLoading) {
                          return const Card(
                            child: Padding(
                              padding: EdgeInsets.all(18),
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        final accrual = rawAccrual is Map
                            ? rawAccrual
                            : const <String, dynamic>{};
                        final annual = rawAnnual is Map
                            ? rawAnnual
                            : const <String, dynamic>{};
                        final carry = rawCarry is Map
                            ? rawCarry
                            : const <String, dynamic>{};
                        final holidays = holidaySnapshot.data!.docs
                            .where((doc) => doc.data()['isDeleted'] != true)
                            .map((doc) => doc.data()['date'])
                            .whereType<String>()
                            .toSet();
                        final lines = buildLeaveBalanceSnapshot(
                          joiningDate: joined,
                          periodStart: DateTime(now.year, now.month),
                          periodEnd: now,
                          exitDate: employeeExitDate(profile),
                          monthlyAccrual: {
                            'Casual Leave': 13 / 12,
                            'Sick Leave': 7 / 12,
                            for (final entry in (accrual as Map).entries)
                              if (entry.value is num)
                                entry.key.toString(): (entry.value as num)
                                    .toDouble(),
                          },
                          annualEntitlements: {
                            for (final entry in (annual as Map).entries)
                              if (entry.value is num)
                                entry.key.toString(): (entry.value as num)
                                    .toDouble(),
                          },
                          approvedLeaves: leaveSnapshot.data!.docs
                              .map(
                                (doc) => Map<String, Object?>.from(doc.data()),
                              )
                              .toList(),
                          holidays: holidays,
                          carryForwardCaps: {
                            for (final entry in (carry as Map).entries)
                              if (entry.value is num)
                                entry.key.toString(): (entry.value as num)
                                    .toDouble(),
                          },
                          approvedLatePenalties: penaltySnapshot.data!.docs
                              .map(
                                (doc) => Map<String, Object?>.from(doc.data()),
                              )
                              .toList(),
                        );
                        final specialEnabled =
                            settings['specialLeaveEnabled'] != false;
                        Widget balanceLine(LeaveBalanceLine line) {
                          final negative = line.closing < 0;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(
                              '${line.name} · opening ${line.opening.toStringAsFixed(2)} + earned ${line.due.toStringAsFixed(2)} − used ${line.taken.toStringAsFixed(2)}${line.latePenaltyDays > 0 ? ' (including ${line.latePenaltyDays.toStringAsFixed(2)} late penalty)' : ''} = ${line.closing.toStringAsFixed(2)}${negative ? ' · negative balance carries forward' : ''}',
                              style: TextStyle(
                                color: negative
                                    ? Theme.of(context).colorScheme.error
                                    : null,
                                fontWeight: negative ? FontWeight.w700 : null,
                              ),
                            ),
                          );
                        }

                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Leave balance · based on date of joining',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Date of joining: ${employeeDateKey(joined)} · ${employeeDateKey(now)}',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                for (final line in lines.where(
                                  (row) =>
                                      row.name != 'Unpaid Leave' &&
                                      (row.name != 'Special Paid Leave' ||
                                          specialEnabled),
                                ))
                                  balanceLine(line),
                                if (specialEnabled)
                                  Text(
                                    'Special paid leave requires Admin approval.',
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
              ),
        );
      },
    );
  }
}

class _ChangePasswordCard extends StatefulWidget {
  const _ChangePasswordCard({required this.user});
  final User user;

  @override
  State<_ChangePasswordCard> createState() => _ChangePasswordCardState();
}

class _ChangePasswordCardState extends State<_ChangePasswordCard> {
  bool _busy = false;

  Future<void> _changePassword() async {
    final formKey = GlobalKey<FormState>();
    final currentPassword = TextEditingController();
    final newPassword = TextEditingController();
    final confirmPassword = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change password'),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: currentPassword,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Current password',
                  ),
                  validator: (value) => (value ?? '').isEmpty
                      ? 'Enter your current password.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: newPassword,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New password'),
                  validator: (value) => (value ?? '').length < 8
                      ? 'Use at least 8 characters.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmPassword,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Confirm new password',
                  ),
                  validator: (value) => value != newPassword.text
                      ? 'The passwords do not match.'
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _busy
                ? null
                : () {
                    if (formKey.currentState!.validate()) {
                      Navigator.pop(dialogContext, true);
                    }
                  },
            child: const Text('Update password'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) {
      currentPassword.dispose();
      newPassword.dispose();
      confirmPassword.dispose();
      return;
    }

    setState(() => _busy = true);
    try {
      final email = widget.user.email;
      if (email == null || email.isEmpty) {
        throw FirebaseAuthException(code: 'user-mismatch');
      }
      await widget.user.reauthenticateWithCredential(
        EmailAuthProvider.credential(
          email: email,
          password: currentPassword.text,
        ),
      );
      await callFsmBackend('invalidateOwnIdentityCredential', const {});
      await clearMilesWebSession();
      await widget.user.updatePassword(newPassword.text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Your password has been updated.')),
        );
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) {
        final message =
            error.code == 'wrong-password' || error.code == 'invalid-credential'
            ? 'The current password is incorrect.'
            : error.code == 'requires-recent-login'
            ? 'Sign in again with your current password, then try once more.'
            : 'Could not change the password. Please try again.';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      currentPassword.dispose();
      newPassword.dispose();
      confirmPassword.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(
        Icons.password_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: const Text('Change password'),
      subtitle: const Text('Change your sign-in password here.'),
      trailing: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.chevron_right),
      onTap: _busy ? null : _changePassword,
    ),
  );
}

class _AdminEmployeeLocationSummary extends StatelessWidget {
  const _AdminEmployeeLocationSummary({
    required this.userId,
    required this.employeeId,
  });
  final String userId;
  final String employeeId;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('attendance')
        .where('userId', isEqualTo: userId)
        .where('workDate', isEqualTo: indiaBusinessDateKey(DateTime.now()))
        .snapshots(),
    builder: (context, attendanceSnapshot) {
      final checkIn = attendanceSnapshot.data?.docs
          .where(
            (doc) =>
                doc.data()['eventType'] == 'checkIn' &&
                doc.data()['voided'] != true,
          )
          .firstOrNull
          ?.data();
      final checkOut = attendanceSnapshot.data?.docs
          .where(
            (doc) =>
                doc.data()['eventType'] == 'checkOut' &&
                doc.data()['voided'] != true,
          )
          .firstOrNull
          ?.data();
      final checkedOut = checkOut != null;
      final checkedIn =
          attendanceSnapshot.data?.docs.any(
            (doc) =>
                doc.data()['eventType'] == 'checkIn' &&
                doc.data()['voided'] != true,
          ) ==
          true;
      final daily =
          'ID ${employeeId.isEmpty ? '—' : employeeId}  ·  In ${checkIn == null ? 'Not checked in' : _eventTime(checkIn['eventAt'])}  ·  Out ${checkOut == null ? 'Not checked out' : _eventTime(checkOut['eventAt'])}';
      if (checkedOut) {
        return Text('$daily\nLocation · updates stopped after check-out');
      }
      if (!checkedIn) return Text('$daily\nLocation · starts after check-in');
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('currentLocations')
            .doc(userId)
            .snapshots(),
        builder: (context, locationSnapshot) {
          final data = locationSnapshot.data?.data();
          final latitude = data?['latitude'];
          final longitude = data?['longitude'];
          if (latitude is num && longitude is num) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$daily\nLocation captured · ${_eventTime(data?['capturedAt'])} · ${_eventTimeAgo(data?['capturedAt'])}',
                ),
                AdminLocationCoordinate(
                  latitude: latitude.toDouble(),
                  longitude: longitude.toDouble(),
                ),
              ],
            );
          }
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('monitoringPreferences')
                .doc(userId)
                .snapshots(),
            builder: (context, preferenceSnapshot) {
              final sharing =
                  preferenceSnapshot.data?.data()?['locationEnabled'] == true;
              return Text(
                '$daily\n${locationSnapshot.hasError
                    ? 'Location: unavailable'
                    : sharing
                    ? 'Location: checked in · waiting for update'
                    : 'Location: not shared yet'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              );
            },
          );
        },
      );
    },
  );
}

class _AdminEmployeeSessionSummary extends StatelessWidget {
  const _AdminEmployeeSessionSummary({required this.userId});
  final String userId;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('activeEmployeeSessions')
        .doc(userId)
        .snapshots(),
    builder: (context, snapshot) {
      final session = snapshot.data?.data();
      if (snapshot.hasError) {
        return const Text('App session · status unavailable');
      }
      if (session == null || session['status'] != 'active') {
        return const Text('App session · signed out');
      }
      return Text(
        'App session · ${session['deviceLabel'] ?? session['platform'] ?? 'Device'} · active · last activity ${_eventTime(session['lastActivityAt'] ?? session['updatedAt'])}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}

String _eventTimeAgo(dynamic value) {
  if (value is! Timestamp) return 'age unavailable';
  final elapsed = DateTime.now().toUtc().difference(value.toDate().toUtc());
  if (elapsed.isNegative) return 'device time is ahead';
  if (elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} hr ago';
  return '${elapsed.inDays} day(s) ago';
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onTap,
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      alignment: Alignment.centerLeft,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Icon(Icons.calendar_month_outlined, size: 17),
            const SizedBox(width: 6),
            Flexible(child: Text(value, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ],
    ),
  );
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Icon(
          Icons.grid_view_rounded,
          color: Colors.white,
          size: 26,
        ),
      ),
      const SizedBox(width: 12),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'ECH EL BEE',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            'FIELD MANAGEMENT',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              letterSpacing: 1.1,
              fontSize: 10,
            ),
          ),
        ],
      ),
    ],
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        subtitle,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  );
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
        child: Icon(icon, color: Theme.of(context).colorScheme.primary),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
    ),
  );
}

class _InfoStrip extends StatelessWidget {
  const _InfoStrip({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Icon(
          Icons.info_outline,
          color: Theme.of(context).colorScheme.primary,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: .18)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            color: color,
            size: 19,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(text, style: TextStyle(color: color, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
      child: Column(
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 34),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    ),
  );
}

class _MessagePage extends StatelessWidget {
  const _MessagePage({
    required this.title,
    required this.message,
    this.icon = Icons.info_outline,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.footer,
  });
  final String title;
  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final String? footer;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _BrandMark(),
                const SizedBox(height: 38),
                CircleAvatar(
                  radius: 34,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .secondaryContainer,
                  child: Icon(
                    icon,
                    color: Theme.of(context).colorScheme.primary,
                    size: 32,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                if (footer != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    footer!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (actionLabel != null)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: onAction,
                      child: Text(actionLabel!),
                    ),
                  ),
                if (secondaryLabel != null)
                  TextButton(
                    onPressed: onSecondary,
                    child: Text(secondaryLabel!),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _LoadingPage extends StatelessWidget {
  const _LoadingPage();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

String _authError(FirebaseAuthException error) {
  switch (error.code) {
    case 'email-already-in-use':
      return 'That username is already in use.';
    case 'invalid-email':
      return 'Enter a valid email address.';
    case 'weak-password':
      return 'Choose a stronger password with at least 6 characters.';
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-credential':
      return 'Username or password is incorrect.';
    case 'too-many-requests':
      return 'Too many attempts. Wait a little and try again.';
    case 'network-request-failed':
      return 'Network unavailable. Check your connection and try again.';
    default:
      return 'Couldn’t complete sign-in. Please try again.';
  }
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _indiaTimestamp(DateTime date) {
  final india = date.toUtc().add(const Duration(minutes: 330));
  return '${india.year.toString().padLeft(4, '0')}-'
      '${india.month.toString().padLeft(2, '0')}-'
      '${india.day.toString().padLeft(2, '0')} '
      '${india.hour.toString().padLeft(2, '0')}:'
      '${india.minute.toString().padLeft(2, '0')}:'
      '${india.second.toString().padLeft(2, '0')} IST';
}

String _friendlyDate(DateTime date) {
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final businessDate = indiaBusinessTime(date);
  return '${days[businessDate.weekday - 1]}, ${businessDate.day} ${months[businessDate.month - 1]} ${businessDate.year}';
}

String _shortDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

String _eventTime(dynamic value) {
  if (value is! Timestamp) return '—';
  final date = indiaBusinessTime(value.toDate());
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minute = date.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${date.hour >= 12 ? 'PM' : 'AM'}';
}

DateTime _timestamp(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value) ?? DateTime(1970);
  if (value is Map && value['seconds'] is num) {
    return DateTime.fromMillisecondsSinceEpoch(
      ((value['seconds'] as num) * 1000).round(),
    );
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}

String _firstName(String? name) {
  final value = (name ?? 'there').trim();
  return value.isEmpty ? 'there' : value.split(RegExp(r'\s+')).first;
}

String _initials(String? name) {
  final parts = (name ?? 'E')
      .trim()
      .split(RegExp(r'\s+'))
      .where((value) => value.isNotEmpty)
      .take(2);
  return parts.map((part) => part[0].toUpperCase()).join();
}

String _greeting() {
  final hour = indiaBusinessTime(DateTime.now()).hour;
  if (hour < 12) return 'morning';
  if (hour < 17) return 'afternoon';
  return 'evening';
}
