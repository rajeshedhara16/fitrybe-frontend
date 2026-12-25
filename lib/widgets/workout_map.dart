import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

/// The street map behind a route.
///
/// CARTO draws "API KEY REQUIRED" across every tile asked for without a key,
/// so with none set no tiles are asked for and the route is drawn on black.
/// A key is free at carto.com/basemaps/apikey. It is part of every request a
/// phone makes, so it is not a secret: paste it into [_key] below, or build
/// with `--dart-define=FITRYBE_MAP_KEY=...`.
class MapTiles {
  MapTiles._();

  static const _key = String.fromEnvironment(
    'FITRYBE_MAP_KEY',
    defaultValue: 'cb1_5v4u_1_b326d2e2adbdb558ad38329c',
  );

  static bool get isAvailable => _key.isNotEmpty;

  static List<Widget> layers(BuildContext context) => [
    if (isAvailable)
      TileLayer(
        urlTemplate:
            'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png?key=$_key',
        subdomains: const ['a', 'b', 'c', 'd'],
        retinaMode: RetinaMode.isHighDensity(context),
        userAgentPackageName: 'com.fitrybe.fitrybe',
      ),
  ];
}

/// Names the map's makers, as using their map requires.
class MapCredit extends StatelessWidget {
  const MapCredit({super.key});

  @override
  Widget build(BuildContext context) => !MapTiles.isAvailable
      ? const SizedBox.shrink()
      : Text(
          '© OpenStreetMap contributors, © CARTO',
          style: GoogleFonts.hankenGrotesk(color: Colors.white54, fontSize: 9),
        );
}

/// A traced route, with its start marked.
List<Widget> routeLayers(List<LatLng> route, {bool markEnd = false}) => [
  if (route.length > 1)
    PolylineLayer(
      polylines: [
        Polyline(
          points: route,
          color: const Color(0xFFFF5722),
          strokeWidth: 5,
          strokeCap: StrokeCap.round,
          strokeJoin: StrokeJoin.round,
        ),
      ],
    ),
  MarkerLayer(
    markers: [
      if (route.length > 1) _dot(route.first, Colors.greenAccent),
      if (route.length > 1 && markEnd)
        _dot(route.last, const Color(0xFFFF5722)),
    ],
  ),
];

Marker _dot(LatLng at, Color color) => Marker(
  point: at,
  width: 16,
  height: 16,
  child: DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2.5),
    ),
  ),
);
