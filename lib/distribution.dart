/// Only the official F-Droid candidate sets this together with Gradle's
/// crosschappFdroid property. The existing Cloud distribution keeps all options.
const isFdroidBuild = bool.fromEnvironment('CROSSCHAPP_FDROID');
