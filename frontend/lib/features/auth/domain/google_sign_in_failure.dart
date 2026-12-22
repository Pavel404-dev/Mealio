enum GoogleSignInIssue {
  unavailable,
  network,
  blocked,
  expired,
  wrongPassword,
  rateLimited,
  unexpected,
}

/// A verified Google address already belongs to a verified password profile.
/// This response is not a session and must never navigate to the home screen.
class GoogleLinkRequired implements Exception {
  const GoogleLinkRequired();
}

class GoogleSignInFailure implements Exception {
  const GoogleSignInFailure(this.issue, {this.retryAfterSeconds});

  final GoogleSignInIssue issue;
  final int? retryAfterSeconds;
}
