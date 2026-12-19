import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_core/shared_core.dart';
import 'screens/dashboard_screen.dart';
import 'screens/provider_jobs_screen.dart';

void main() {
  runApp(const ProviderApp());
}

ThemeData get _providerTheme {
  const blue = Color(0xFF006B8F);
  final scheme = ColorScheme.fromSeed(
      seedColor: blue, primary: blue, surface: Colors.white);
  final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: blue, width: 2));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'serif',
    scaffoldBackgroundColor: Colors.white,
    appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: blue,
        centerTitle: true),
    inputDecorationTheme: InputDecorationTheme(
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
            borderSide: const BorderSide(color: blue, width: 3))),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
            backgroundColor: blue,
            foregroundColor: Colors.white,
            minimumSize: const Size(48, 48))),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: blue,
            foregroundColor: Colors.white,
            minimumSize: const Size(48, 48))),
  );
}

class ProviderApp extends StatelessWidget {
  const ProviderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ICHTHYS Provider',
      theme: _providerTheme,
      debugShowCheckedModeBanner: false,
      home: const AuthWrapper(),
    );
  }
}

class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  final AuthService _authService = AuthService();
  final BiometricService _biometricService = BiometricService();
  StreamSubscription<AuthStatus>? _authSubscription;

  bool _isLoading = true;
  bool _isLoggedIn = false;
  bool _showLockScreen = false;

  @override
  void initState() {
    super.initState();
    _checkInitialAuth();
    _authSubscription = _authService.status.listen((status) {
      if (status == AuthStatus.unauthenticated) {
        setState(() {
          _isLoggedIn = false;
          _showLockScreen = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _checkInitialAuth() async {
    final token = await _authService.getToken();
    if (token != null) {
      // Pre-verify token before showing biometric lock
      final bool isValid = await _authService.verifyMe();
      if (!isValid) {
        final stillExists = await _authService.getToken();
        if (stillExists == null) {
          if (mounted) {
            setState(() {
              _isLoggedIn = false;
              _isLoading = false;
            });
          }
          return;
        }
      } else {
        if (_authService.currentUser == null) {
          await _authService.getProfile();
        }
      }

      final isSupported = await _biometricService.isBiometricsSupported();
      if (isSupported) {
        final enrolled = await _biometricService.isBiometricsEnabled();
        if (enrolled) {
          setState(() {
            _showLockScreen = true;
            _isLoading = false;
          });
        } else {
          // If not enrolled but token exists, force enroll and lock
          await _biometricService.setBiometricsEnabled(true);
          setState(() {
            _showLockScreen = true;
            _isLoading = false;
          });
        }
      } else {
        setState(() {
          _isLoggedIn = true;
          _isLoading = false;
        });
      }
    } else {
      setState(() {
        _isLoggedIn = false;
        _isLoading = false;
      });
    }
  }

  void _handleSignOut() async {
    await _biometricService.clearSettings();
    await _authService.logout();
    setState(() {
      _isLoggedIn = false;
      _showLockScreen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_showLockScreen) {
      return BiometricLockScreen(
        onUnlockSuccess: () {
          setState(() {
            _showLockScreen = false;
            _isLoggedIn = true;
          });
        },
        onSignOut: _handleSignOut,
      );
    }

    if (_isLoggedIn) {
      return const ProviderMainContainer();
    } else {
      return LoginScreen(
        role: 'provider',
        onLoginSuccess: () {
          setState(() {
            _isLoggedIn = true;
            _showLockScreen = false;
          });
        },
      );
    }
  }
}

class ProviderMainContainer extends StatefulWidget {
  const ProviderMainContainer({super.key});

  @override
  State<ProviderMainContainer> createState() => _ProviderMainContainerState();
}

class _ProviderMainContainerState extends State<ProviderMainContainer> {
  int _currentIndex = 0;

  final ValueNotifier<int> _refresh = ValueNotifier(0);
  late final List<Widget> _tabs = [
    DashboardScreen(refreshSignal: _refresh),
    const SizedBox.shrink(),
    const SizedBox.shrink(),
    const ProfileScreen(),
  ];

  @override
  void dispose() {
    _refresh.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    setState(() {
      _currentIndex = index;
      // Reload work and offers whenever opened, including after a job changes.
      if (index == 1) _tabs[1] = ProviderJobsScreen(key: UniqueKey());
      if (index == 2) _tabs[2] = ProviderBidsScreen(key: UniqueKey());
    });
    if (index == 0) _refresh.value++;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: _tabs),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: _selectTab,
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.explore_outlined), label: 'Discover'),
          NavigationDestination(icon: Icon(Icons.work_outline), label: 'Jobs'),
          NavigationDestination(
              icon: Icon(Icons.local_offer_outlined), label: 'Offers'),
          NavigationDestination(
              icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
      ),
    );
  }
}
