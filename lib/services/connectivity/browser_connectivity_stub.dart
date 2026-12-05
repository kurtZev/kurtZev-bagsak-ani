/// Android, iOS and desktop builds: no browser connectivity events. The app
/// keeps its existing behaviour there (requests simply fail when offline).
bool browserIsOnline() => true;

void listenToBrowserConnectivity(void Function(bool online) onChange) {}
