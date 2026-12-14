/// OAuth *web* client ID used as `serverClientId` by Google Sign-In on Android.
/// Supplied at build time: `--dart-define=GOOGLE_SERVER_CLIENT_ID=<id>.apps.googleusercontent.com`.
/// Not a secret; it only works together with an Android OAuth client registered
/// for this package name and the signing key's SHA-1 in the same Cloud project.
const String googleServerClientId =
    String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

/// Account-based Google authorization (Android). Access tokens are issued and
/// cached by Google Play services, so no refresh token or client secret is stored.
abstract interface class GoogleAccountAuth {
  /// Whether this build has the configuration sign-in needs.
  bool get isConfigured;

  /// Whether the user completed sign-in and hasn't signed out since.
  Future<bool> isSignedIn();

  /// Email of the signed-in account, if known.
  Future<String?> signedInEmail();

  /// Interactive sign-in plus consent for [scopes]. Must be user-initiated.
  Future<void> signIn(List<String> scopes);

  /// Returns an access token for [scopes] without UI, or null if the user must
  /// approve access again.
  Future<String?> accessToken(List<String> scopes);

  /// Drops [accessToken] from local caches after the API rejected it.
  Future<void> invalidate(String accessToken);

  /// Signs out and revokes the app's access.
  Future<void> signOut();
}
