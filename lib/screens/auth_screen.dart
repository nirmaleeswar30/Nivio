import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nivio/core/theme.dart';
import 'package:nivio/providers/auth_provider.dart';
import 'package:nivio/providers/watchlist_provider.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  bool _isLoading = false;

  /// Google Sign-In is supported on Android
  bool get _supportsGoogleSignIn => true;

  /// Desktop sign-in finishes in the system browser, not in the app.
  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> _signInWithGoogle() async {
    _authLog('Sign in with Google tapped');
    if (!_supportsGoogleSignIn) return;

    setState(() => _isLoading = true);

    try {
      final authService = ref.read(authServiceProvider);
      final watchlistService = ref.read(watchlistServiceProvider);
      _authLog('Starting Google sign-in');
      final result = await authService.signInWithGoogle();
      _authLog(result == null
          ? 'Google sign-in returned no user (cancelled)'
          : 'Signed in as ${result.user?.email}; syncing watchlist');

      if (result != null) {
        // Pull watchlist from cloud first (handles fresh installs / new devices)
        await watchlistService.downloadFromCloud();
        // Then push any local-only items to cloud
        await watchlistService.syncAllToCloud();
        _authLog('Watchlist sync done');

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Signed in successfully!'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e, st) {
      _authLog('Google sign-in failed: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sign in failed: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _signInAnonymously() async {
    setState(() => _isLoading = true);

    try {
      final authService = ref.read(authServiceProvider);
      await authService.signInAnonymously();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Continuing as guest'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to sign in: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [NivioTheme.netflixBlack, Color(0xFF000000)],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Logo
              Image.asset(
                'assets/images/nivio-dark.png',
                height: 180,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32.0),
                child: Text(
                  'Unlimited movies, TV shows, and more',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32.0),
                child: Text(
                  'Sign in to sync your watchlist across devices',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: Colors.white70),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 64),

              // Sign In Buttons
              if (_isLoading) ...[
                CircularProgressIndicator(
                  color: NivioTheme.accentColorOf(context),
                ),
                if (_isDesktop) ...[
                  const SizedBox(height: 24),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 32.0),
                    child: Text(
                      'Continue signing in with Google in your browser.\n'
                      'If no tab opened, check your browser window.',
                      style: TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ] else ...[
                // Google Sign In Button (only show on supported platforms)
                if (_supportsGoogleSignIn) ...[
                  ElevatedButton.icon(
                    onPressed: _signInWithGoogle,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 16,
                      ),
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black87,
                    ),
                    icon: Icon(Icons.login, size: 24),
                    label: const Text(
                      'SIGN IN WITH GOOGLE',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // Guest/Anonymous Button (or main button on Windows/Linux)
                if (_supportsGoogleSignIn)
                  OutlinedButton(
                    onPressed: _signInAnonymously,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 16,
                      ),
                      side: BorderSide(color: Colors.white70, width: 2),
                      foregroundColor: Colors.white,
                    ),
                    child: const Text(
                      'CONTINUE AS GUEST',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  )
                else
                  // On Windows/Linux, show a primary button for guest mode
                  ElevatedButton.icon(
                    onPressed: _signInAnonymously,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 16,
                      ),
                      backgroundColor: NivioTheme.accentColorOf(context),
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    ),
                    icon: Icon(Icons.play_arrow, size: 24),
                    label: const Text(
                      'GET STARTED',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 48.0),
                  child: Text(
                    _supportsGoogleSignIn
                        ? 'Guest mode: Your watchlist will only be saved locally'
                        : 'Your watchlist will be saved locally on this device',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: Colors.white60),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Printed in release builds too, so sign-in problems show up in the terminal.
void _authLog(String message) => debugPrint('[Auth] $message');
