/// Human-visible build stamp, bumped every batch.
///
/// The versionName only moves at release milestones (it sat
/// at the inherited 2.4.3 until batch 77 set Anikumo's own
/// 1.0.0), so support screenshots cannot distinguish builds
/// by version alone — the tenth build was once mistaken for
/// the ninth because of exactly that. The diagnostics pages
/// show this stamp; when a user reports a bug, the stamp in
/// their report pins the build down.
const String kAnikumoBuildStamp = 'B416';

/// Release version this build belongs to (pubspec
/// versionName without build number). Hotfix display
/// appends .<seq>f, e.g. 1.6.1.1f. Update at release.
const String kAnikumoBaseVersion = '1.6.1';
