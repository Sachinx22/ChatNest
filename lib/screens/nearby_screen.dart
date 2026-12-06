import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

class _Place {
  final String name;
  final String subtitle;
  final LatLng point;

  const _Place({
    required this.name,
    required this.subtitle,
    required this.point,
  });
}

class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key});

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen> {
  // Used when location is blocked: KIIT, Bhubaneswar
  static const LatLng defaultCenter = LatLng(20.3555, 85.8195);
  static const int radiusMeters = 3000;

  final MapController mapController = MapController();
  final TextEditingController searchController = TextEditingController();

  bool mapReady = false;

  LatLng? myPoint;
  List<_Place> places = [];
  _Place? selected;

  bool isLocating = false;
  bool isSearching = false;
  String message = 'Location not detected yet';
  String? activeCategory;

  @override
  void initState() {
    super.initState();
    locate();
  }

  @override
  void dispose() {
    searchController.dispose();
    mapController.dispose();
    super.dispose();
  }

  void moveTo(LatLng point, double zoom) {
    if (mapReady) {
      mapController.move(point, zoom);
    }
  }

  void showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  // ---------------- LOCATION ----------------

  Future<void> locate() async {
    setState(() {
      isLocating = true;
      message = 'Getting your location...';
    });

    try {
      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() {
          isLocating = false;
          message =
              'Location is blocked. Showing KIIT, Bhubaneswar instead. Allow location in your browser or phone settings to use your real position.';
        });
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );

      final point = LatLng(position.latitude, position.longitude);

      if (!mounted) return;
      setState(() {
        myPoint = point;
        isLocating = false;
        message = 'Your current location has been detected.';
      });
      moveTo(point, 15);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isLocating = false;
        message =
            'Could not get your location. Showing KIIT, Bhubaneswar instead.';
      });
    }
  }

  LatLng get searchCenter => myPoint ?? defaultCenter;

  // ---------------- SEARCH ANY PLACE (Nominatim) ----------------

  Future<void> searchPlace(String query) async {
    final text = query.trim();
    if (text.isEmpty) {
      showSnack('Please enter a place name.');
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      isSearching = true;
      activeCategory = null;
      selected = null;
    });

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': text,
        'format': 'json',
        'limit': '10',
      });

      final response =
          await http.get(uri).timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception('Search failed');
      }

      final List data = jsonDecode(response.body) as List;

      final found = data.map<_Place>((item) {
        final full = (item['display_name'] ?? '').toString();
        final parts = full.split(',');
        return _Place(
          name: parts.first.trim(),
          subtitle: parts.skip(1).take(3).join(',').trim(),
          point: LatLng(
            double.parse(item['lat'].toString()),
            double.parse(item['lon'].toString()),
          ),
        );
      }).toList();

      if (!mounted) return;
      setState(() {
        places = found;
        isSearching = false;
        message = found.isEmpty
            ? 'No places found for "$text".'
            : '${found.length} place(s) found for "$text".';
      });

      if (found.isNotEmpty) {
        selectPlace(found.first);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isSearching = false;
        message = 'Search failed. Check your internet and try again.';
      });
    }
  }

  // ---------------- NEARBY CATEGORIES (Overpass) ----------------

  Future<void> searchCategory(String category, String amenityTypes) async {
    if (category == 'KIIT Campuses') {
      activeCategory = category;
      searchController.text = 'KIIT Bhubaneswar';
      await searchPlace('KIIT Bhubaneswar');
      if (mounted) setState(() => activeCategory = category);
      return;
    }

    FocusScope.of(context).unfocus();

    setState(() {
      isSearching = true;
      activeCategory = category;
      selected = null;
      places = [];
    });

    final center = searchCenter;
    final lat = center.latitude;
    final lon = center.longitude;

    final filter =
        '["amenity"~"^($amenityTypes)\$"](around:$radiusMeters,$lat,$lon);';

    final query = '[out:json][timeout:20];('
        'node$filter'
        'way$filter'
        ');out center 60;';

    try {
      final response = await http
          .post(
            Uri.parse('https://overpass-api.de/api/interpreter'),
            body: {'data': query},
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200) {
        throw Exception('Overpass error');
      }

      final Map<String, dynamic> data = jsonDecode(response.body);
      final List elements = (data['elements'] ?? []) as List;

      const distance = Distance();
      final List<_Place> found = [];

      for (final el in elements) {
        final tags = (el['tags'] ?? {}) as Map;
        final name = tags['name']?.toString();
        if (name == null || name.isEmpty) continue;

        final latValue = el['lat'] ?? el['center']?['lat'];
        final lonValue = el['lon'] ?? el['center']?['lon'];
        if (latValue == null || lonValue == null) continue;

        final point = LatLng(
          (latValue as num).toDouble(),
          (lonValue as num).toDouble(),
        );

        final meters = distance.as(LengthUnit.Meter, center, point);
        final km = (meters / 1000).toStringAsFixed(1);
        final type = (tags['amenity'] ?? '').toString().replaceAll('_', ' ');

        found.add(_Place(
          name: name,
          subtitle: '$km km away  •  $type',
          point: point,
        ));
      }

      found.sort((a, b) => distance
          .as(LengthUnit.Meter, center, a.point)
          .compareTo(distance.as(LengthUnit.Meter, center, b.point)));

      if (!mounted) return;
      setState(() {
        places = found.take(30).toList();
        isSearching = false;
        message = found.isEmpty
            ? 'No $category found within ${radiusMeters ~/ 1000} km.'
            : '${places.length} $category found near you.';
      });

      if (places.isNotEmpty) {
        moveTo(center, 14);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        isSearching = false;
        message =
            'Could not load $category. The free map server may be busy, please try again in a moment.';
      });
    }
  }

  // ---------------- SELECT / DIRECTIONS ----------------

  void selectPlace(_Place place) {
    setState(() {
      selected = place;
    });
    moveTo(place.point, 16);
  }

  Future<void> openDirections(_Place place) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1'
      '&destination=${place.point.latitude},${place.point.longitude}',
    );

    try {
      final opened =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) throw Exception('Could not open');
    } catch (_) {
      showSnack('Could not open directions.');
    }
  }

  // ---------------- UI ----------------

  List<Marker> buildMarkers() {
    final markers = <Marker>[];

    for (final place in places) {
      final isSelected = identical(place, selected);
      markers.add(
        Marker(
          point: place.point,
          width: 44,
          height: 44,
          child: GestureDetector(
            onTap: () => selectPlace(place),
            child: Icon(
              Icons.location_on,
              size: isSelected ? 44 : 34,
              color: isSelected ? Colors.green.shade800 : Colors.red,
            ),
          ),
        ),
      );
    }

    if (myPoint != null) {
      markers.add(
        Marker(
          point: myPoint!,
          width: 28,
          height: 28,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.blue,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
            ),
          ),
        ),
      );
    }

    return markers;
  }

  Widget categoryChip({
    required IconData icon,
    required String title,
    required Color color,
    required VoidCallback onTap,
  }) {
    final bool active = activeCategory == title;

    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: ActionChip(
        avatar: Icon(icon, color: active ? Colors.white : color, size: 18),
        label: Text(
          title,
          style: TextStyle(color: active ? Colors.white : null),
        ),
        backgroundColor: active ? color : color.withValues(alpha: 0.12),
        side: BorderSide.none,
        onPressed: isSearching ? null : onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Nearby',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
      ),
      body: Column(
        children: [
          // Search box
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: searchPlace,
              decoration: InputDecoration(
                hintText: 'Search any place...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: isSearching
                      ? null
                      : () => searchPlace(searchController.text),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),

          // Category chips
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                categoryChip(
                  icon: Icons.local_hospital,
                  title: 'Hospitals',
                  color: Colors.red,
                  onTap: () => searchCategory('Hospitals', 'hospital|clinic'),
                ),
                categoryChip(
                  icon: Icons.school,
                  title: 'Colleges',
                  color: Colors.blue,
                  onTap: () =>
                      searchCategory('Colleges', 'college|university'),
                ),
                categoryChip(
                  icon: Icons.restaurant,
                  title: 'Food Shops',
                  color: Colors.orange,
                  onTap: () => searchCategory(
                    'Food Shops',
                    'restaurant|cafe|fast_food|food_court',
                  ),
                ),
                categoryChip(
                  icon: Icons.location_city,
                  title: 'KIIT Campuses',
                  color: Colors.purple,
                  onTap: () => searchCategory('KIIT Campuses', ''),
                ),
                categoryChip(
                  icon: Icons.explore,
                  title: 'All Places',
                  color: Colors.green,
                  onTap: () => searchCategory(
                    'All Places',
                    'hospital|clinic|college|university|school|restaurant|cafe|pharmacy|bank|atm|fuel|place_of_worship',
                  ),
                ),
              ],
            ),
          ),

          // Map
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  children: [
                    FlutterMap(
                      mapController: mapController,
                      options: MapOptions(
                        initialCenter: searchCenter,
                        initialZoom: 14,
                        onMapReady: () {
                          mapReady = true;
                          if (myPoint != null) moveTo(myPoint!, 15);
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.example.chat_nest',
                        ),
                        MarkerLayer(markers: buildMarkers()),
                        const RichAttributionWidget(
                          attributions: [
                            TextSourceAttribution(
                              'OpenStreetMap contributors',
                            ),
                          ],
                        ),
                      ],
                    ),
                    Positioned(
                      right: 12,
                      top: 12,
                      child: FloatingActionButton.small(
                        heroTag: 'nearby_my_location',
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                        onPressed: isLocating ? null : locate,
                        child: isLocating
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.my_location),
                      ),
                    ),
                    if (isSearching)
                      const Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        child: LinearProgressIndicator(),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Status line
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(
                  myPoint != null
                      ? Icons.check_circle
                      : Icons.location_searching,
                  color: myPoint != null ? Colors.green : Colors.orange,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),

          // Results list
          Expanded(
            flex: 4,
            child: places.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Search a place or pick a category above.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 6, bottom: 12),
                    itemCount: places.length,
                    itemBuilder: (context, index) {
                      final place = places[index];
                      final bool isSelected = identical(place, selected);

                      return ListTile(
                        selected: isSelected,
                        selectedTileColor: Colors.green.shade50,
                        leading: const CircleAvatar(
                          backgroundColor: Color(0xFFE8F5E9),
                          child: Icon(Icons.place, color: Colors.green),
                        ),
                        title: Text(
                          place.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          place.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          tooltip: 'Directions',
                          icon: const Icon(Icons.directions),
                          color: Colors.green,
                          onPressed: () => openDirections(place),
                        ),
                        onTap: () => selectPlace(place),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}