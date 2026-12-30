import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dsh_remote/dsh_remote.dart' as remote;

import '../network_watch.dart';

enum RemoteNetworkRoute { local, remote, unknown }

enum RemoteTransportPreference { automatic, skipTurn, turnFirst, relayOnly, cellularRelay }

RemoteNetworkRoute remoteNetworkRoute(List<ConnectivityResult> interfaces) {
  if (interfaces.contains(ConnectivityResult.wifi) || interfaces.contains(ConnectivityResult.ethernet)) {
    return RemoteNetworkRoute.local;
  }
  if (interfaces.contains(ConnectivityResult.mobile)) {
    return RemoteNetworkRoute.remote;
  }
  return RemoteNetworkRoute.unknown;
}

/// A phone providing a hotspot can report only its cellular uplink. Keep
/// LAN eligible in the same direct ICE attempt. The changed order still
/// distinguishes cellular from Wi-Fi for the failed-path cooldown.
List<remote.RemoteTransportMode> transportsForRemoteRoute(RemoteNetworkRoute route) =>
    route == RemoteNetworkRoute.remote
    ? const [
        remote.RemoteTransportMode.p2p,
        remote.RemoteTransportMode.lan,
        remote.RemoteTransportMode.turn,
        remote.RemoteTransportMode.relay,
      ]
    : remote.RemoteTransportMode.values;

Future<RemoteNetworkRoute> resolveRemoteNetworkRoute() async {
  try {
    return remoteNetworkRoute(await currentConnectivity().timeout(const Duration(seconds: 2)));
  } catch (_) {
    return RemoteNetworkRoute.unknown;
  }
}
