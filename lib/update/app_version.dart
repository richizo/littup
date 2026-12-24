final _tagPattern = RegExp(r'^v(\d{1,5})\.(\d{1,5})\.(\d{1,5})$');
final _versionPattern = RegExp(r'^(\d{1,5})\.(\d{1,5})\.(\d{1,5})$');

/// Strict `major.minor.patch`. Anything else (pre-release suffix, build
/// number, padding) is rejected instead of guessed at, so a malformed tag can
/// never produce an update offer.
class AppVersion implements Comparable<AppVersion> {
  final int major;
  final int minor;
  final int patch;

  const AppVersion(this.major, this.minor, this.patch);

  /// Parses a release tag such as `v0.1.10`; null when it does not match.
  static AppVersion? parseTag(String tag) => _from(_tagPattern.firstMatch(tag));

  /// Parses `PackageInfo.version` such as `0.1.9`; null when it does not match.
  static AppVersion? parseInstalled(String version) =>
      _from(_versionPattern.firstMatch(version));

  static AppVersion? _from(RegExpMatch? m) {
    if (m == null) return null;
    return AppVersion(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
  }

  String get tag => 'v$this';

  @override
  int compareTo(AppVersion other) {
    final byMajor = major.compareTo(other.major);
    if (byMajor != 0) return byMajor;
    final byMinor = minor.compareTo(other.minor);
    if (byMinor != 0) return byMinor;
    return patch.compareTo(other.patch);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
