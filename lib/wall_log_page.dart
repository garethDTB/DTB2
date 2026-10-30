import 'dart:convert';

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter/services.dart' show rootBundle;

import 'package:shared_preferences/shared_preferences.dart';

import 'package:provider/provider.dart';

import 'package:dropdown_button2/dropdown_button2.dart';

import 'package:flutter_map/flutter_map.dart';

import 'package:latlong2/latlong.dart';

import 'package:geolocator/geolocator.dart';

import 'package:path_provider/path_provider.dart';

import '../main.dart'; // gives access to routeObserver

import 'logbook_and_leaderboard_page.dart';

import 'auth_state.dart';

import 'login_page.dart';

import 'load_problems_page.dart';

import 'create_problem_page.dart';

import 'settings_page.dart';

import 'services/api_service.dart';

import 'wall_news_widget.dart';

import 'features/problem_detail/presentation/problem_detail_page.dart';

import 'services/websocket_service.dart';

import 'log_book_page.dart';

import 'models/session.dart';

import 'mirror_utils.dart';

import 'providers/problems_provider.dart';

// ✅ Dropbox services

import 'services/dropbox_auth_service.dart';

import 'services/dropbox_file_service.dart';

import 'services/ble_cast_service.dart';

class WallLogPage extends StatefulWidget {
  const WallLogPage({super.key});

  @override
  State<WallLogPage> createState() => _WallLogPageState();
}

class _WallLogPageState extends State<WallLogPage>
    with RouteAware, WidgetsBindingObserver {
  List<Map<String, String>> walls = [];

  String? selectedWall;

  String? lastWall;

  String? _highlightWall; // nearest wall highlight

  Position? _userPosition;

  bool _locationDenied = false;

  final Map<String, List<String>> _wallSuperusers = {};

  List<Session> _sessions = [];

  bool _loadingSessions = false;

  final MapController _mapController = MapController();

  final TextEditingController _searchController = TextEditingController();

  final ScrollController _pageScrollController = ScrollController();
  final GlobalKey _wallNewsAnchorKey = GlobalKey();

  SharedPreferences? _prefs;

  // ✅ Dropbox services

  final dropboxAuth = DropboxAuthService();

  late final DropboxFileService dropboxFileService;

  // ✅ Wall loading overlay

  bool _isLoadingWall = false;

  String _loadingMessage = "";

  // ✅ Drafts

  bool _hasWallDrafts = false;

  // ---------------- HELPERS ----------------

  List<Map<String, String>> _boardsNearUser({double radiusMeters = 100}) {
    if (_userPosition == null) return [];

    final nearby = walls.where((w) {
      final lat = double.tryParse(w['lat'] ?? '');

      final lon = double.tryParse(w['lon'] ?? '');

      if (lat == null || lon == null) return false;

      final distance = Geolocator.distanceBetween(
        _userPosition!.latitude,

        _userPosition!.longitude,

        lat,

        lon,
      );

      w['computedDistance'] = distance.toString();

      return distance <= radiusMeters;
    }).toList();

    nearby.sort((a, b) {
      final da = double.tryParse(a['computedDistance'] ?? '9999999') ?? 9999999;

      final db = double.tryParse(b['computedDistance'] ?? '9999999') ?? 9999999;

      return da.compareTo(db);
    });

    return nearby;
  }

  List<Map<String, String>> _boardsNearWall(String wallId) {
    final selected = _findWall(wallId);

    if (selected == null) return [];

    final selectedLat = double.tryParse(selected['lat'] ?? '');

    final selectedLon = double.tryParse(selected['lon'] ?? '');

    if (selectedLat == null || selectedLon == null) return [selected];

    return walls.where((w) {
      final lat = double.tryParse(w['lat'] ?? '');

      final lon = double.tryParse(w['lon'] ?? '');

      if (lat == null || lon == null) return false;

      final distance = Geolocator.distanceBetween(
        selectedLat,

        selectedLon,

        lat,

        lon,
      );

      return distance <= 100;
    }).toList();
  }

  Map<String, String>? _findWall(String wallId) {
    try {
      return walls.firstWhere((w) => w['appName'] == wallId);
    } catch (_) {
      return null;
    }
  }

  Widget _menuButton({required String label, required VoidCallback onPressed}) {
    return ElevatedButton(
      onPressed: onPressed,

      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),

        textStyle: const TextStyle(fontSize: 18),
      ),

      child: Text(label),
    );
  }

  Widget _nearestWallBanner() {
    final w = _findWall(_highlightWall!);

    final name = "${w?['userName'] ?? _highlightWall!} (nearest)";

    return Card(
      elevation: 2,

      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),

      child: ListTile(
        leading: const Icon(Icons.place),

        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),

        trailing: TextButton(
          onPressed: () => _enterWall(_highlightWall!),

          child: const Text("Select"),
        ),
      ),
    );
  }

  Widget _buildMap() {
    if (_userPosition == null && selectedWall == null) {
      return const SizedBox.shrink();
    }

    LatLng initialCenter;

    if (selectedWall != null) {
      final wallData = _findWall(selectedWall!);

      final lat = double.tryParse(wallData?['lat'] ?? '');

      final lon = double.tryParse(wallData?['lon'] ?? '');

      if (lat != null && lon != null) {
        initialCenter = LatLng(lat, lon);
      } else {
        initialCenter = LatLng(
          _userPosition?.latitude ?? 0,

          _userPosition?.longitude ?? 0,
        );
      }
    } else {
      initialCenter = LatLng(_userPosition!.latitude, _userPosition!.longitude);
    }

    final markers = <Marker>[
      if (_userPosition != null)
        Marker(
          point: LatLng(_userPosition!.latitude, _userPosition!.longitude),

          width: 40,

          height: 40,

          child: const Icon(Icons.my_location, color: Colors.blue, size: 32),
        ),

      ...walls.map((w) {
        final lat = double.tryParse(w['lat'] ?? '');

        final lon = double.tryParse(w['lon'] ?? '');

        if (lat == null || lon == null) return null;

        final isSelected = w['appName'] == selectedWall;

        return Marker(
          point: LatLng(lat, lon),

          width: 40,

          height: 40,

          child: GestureDetector(
            onTap: () => _enterWall(w['appName']!),

            child: Icon(
              Icons.location_pin,

              color: isSelected ? Colors.red : Colors.green,

              size: isSelected ? 40 : 30,
            ),
          ),
        );
      }).whereType<Marker>(),
    ];

    return SizedBox(
      height: MediaQuery.of(context).size.height / 3,

      child: FlutterMap(
        mapController: _mapController,

        options: MapOptions(initialCenter: initialCenter, initialZoom: 13),

        children: [
          TileLayer(
            urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",

            userAgentPackageName: 'com.example.dtb2',
          ),

          MarkerLayer(markers: markers),
        ],
      ),
    );
  }

  Future<File> _getLocalWallFile(String wallId, String filename) async {
    final dir = await getApplicationDocumentsDirectory();

    final wallDir = Directory('${dir.path}/walls/$wallId');

    if (!await wallDir.exists()) {
      await wallDir.create(recursive: true);
    }

    return File('${wallDir.path}/$filename');
  }

  Future<bool> _hasDrafts(String wallId) async {
    final dir = await getApplicationDocumentsDirectory();

    final draftFile = File("${dir.path}/${wallId}_drafts.csv");

    if (!await draftFile.exists()) return false;

    final lines = await draftFile.readAsLines();

    // Remove empty lines

    final usable = lines.where((l) => l.trim().isNotEmpty).toList();

    // 🟦 NEW RULE:

    // If there's at least 1 usable line, we have a draft.

    return usable.isNotEmpty;
  }

  List<DropdownMenuItem<String>> _buildWallDropdownItems() {
    final nearestGroup = _boardsNearUser(radiusMeters: 100);

    final nearestIds = nearestGroup
        .map((w) => w['appName'])
        .whereType<String>()
        .toSet();

    final otherWalls = walls
        .where((w) => !nearestIds.contains(w['appName']))
        .toList();

    final items = <DropdownMenuItem<String>>[];

    if (nearestGroup.isNotEmpty) {
      items.add(
        const DropdownMenuItem<String>(
          enabled: false,

          value: null,

          child: Padding(
            padding: EdgeInsets.only(bottom: 6),

            child: Text(
              "Nearest Wall",

              style: TextStyle(
                fontWeight: FontWeight.bold,

                color: Colors.blueGrey,

                fontSize: 14,
              ),
            ),
          ),
        ),
      );

      for (final w in nearestGroup) {
        items.add(_wallDropdownItem(w, isNearest: true));
      }

      items.add(
        const DropdownMenuItem<String>(
          enabled: false,

          value: null,

          child: Divider(thickness: 1, height: 1),
        ),
      );
    }

    for (final w in otherWalls) {
      items.add(_wallDropdownItem(w));
    }

    return items;
  }

  DropdownMenuItem<String> _wallDropdownItem(
    Map<String, String> w, {

    bool isNearest = false,
  }) {
    final appName = w['appName'] ?? '';

    final userName = w['userName'] ?? '';

    final distMeters = double.tryParse(w['computedDistance'] ?? '') ?? -1;

    final distKm = distMeters > 0
        ? "${(distMeters / 1000).toStringAsFixed(1)} km"
        : "";

    return DropdownMenuItem<String>(
      value: appName,

      child: Row(
        children: [
          Expanded(
            child: Text(
              userName,

              maxLines: 1,

              overflow: TextOverflow.ellipsis,

              style: TextStyle(
                fontWeight: isNearest ? FontWeight.bold : FontWeight.normal,

                color: isNearest ? Colors.blue : null,
              ),
            ),
          ),

          if (distKm.isNotEmpty) ...[
            const SizedBox(width: 8),

            Text(
              distKm,

              style: TextStyle(color: Colors.grey[600], fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    routeObserver.subscribe(this, ModalRoute.of(context)! as PageRoute);
  }

  @override
  void didPopNext() async {
    // Called when returning to this page from CreateProblemPage

    if (selectedWall != null) {
      final hasDrafts = await _hasDrafts(selectedWall!);

      if (mounted) {
        setState(() {
          _hasWallDrafts = hasDrafts;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    dropboxFileService = DropboxFileService(dropboxAuth);

    () async {
      try {
        await _initPrefs();

        await _getUserLocation();

        await _loadWalls();

        await _loadLastWall();
      } catch (e) {
        debugPrint("⚠️ initState error: $e");
      }
    }();
  }

  Future<void> _initPrefs() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint("⚠️ SharedPreferences init failed: $e");
    }
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);

    WidgetsBinding.instance.removeObserver(this);

    _searchController.dispose();
    _pageScrollController.dispose();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      await _getUserLocation();

      await _loadWalls();

      if (selectedWall != null) {
        _refreshDraftsStatus();
      }
    }
  }

  Future<void> _refreshDraftsStatus() async {
    if (selectedWall == null) return;

    final hasDrafts = await _hasDrafts(selectedWall!);

    if (mounted) {
      setState(() {
        _hasWallDrafts = hasDrafts;
      });
    }
  }

  /// ✅ Load walllist.csv from Dropbox (fallback to cache/assets)

  Future<void> _loadWalls() async {
    String raw = "";

    // ----------------------------------------------------------------------------

    // 1. LOAD THE RAW CSV (Dropbox → cache → asset)

    // ----------------------------------------------------------------------------

    try {
      final file = await dropboxFileService.downloadAndCacheFile(
        "global",

        "/walllist.csv",

        "walllist.csv",
      );

      raw = await file.readAsString();

      debugPrint("✅ Loaded walllist.csv from Dropbox");
    } catch (e) {
      try {
        final dir = await getApplicationDocumentsDirectory();

        final cacheFile = File("${dir.path}/walls/global/walllist.csv");

        if (await cacheFile.exists()) {
          raw = await cacheFile.readAsString();

          debugPrint("⚠️ Dropbox failed, using cached walllist.csv");
        } else {
          raw = await rootBundle.loadString('assets/walllist.csv');

          debugPrint("⚠️ Using asset walllist.csv");
        }
      } catch (_) {
        raw = await rootBundle.loadString('assets/walllist.csv');

        debugPrint("⚠️ Total fallback: asset walllist.csv");
      }
    }

    if (raw.isEmpty) return;

    final lines = const LineSplitter().convert(raw);

    if (lines.isEmpty) return;

    // ----------------------------------------------------------------------------

    // 2. PARSE CSV INTO MAPS

    // ----------------------------------------------------------------------------

    final data = lines.map((line) {
      final values = line.split(',');

      return {
        'appName': values.length > 6 ? values[6].trim() : "",

        'friendly-name': values.length > 2 ? values[2].trim() : "",

        'board_angle': values.length > 3 ? values[3].trim() : "",

        'userName': [
          if (values.length > 2) values[2].trim(),

          if (values.length > 3) values[3].trim(),
        ].join(" ").trim(),

        'lat': values.length > 4 ? values[4].trim() : "",

        'lon': values.length > 5 ? values[5].trim() : "",
      };
    }).toList();

    // ----------------------------------------------------------------------------

    // 3. COMPUTE DISTANCE FOR EVERY WALL  (STEP 1)

    // ----------------------------------------------------------------------------

    if (_userPosition != null) {
      for (final w in data) {
        final lat = double.tryParse(w['lat'] ?? '');

        final lon = double.tryParse(w['lon'] ?? '');

        if (lat != null && lon != null) {
          final dist = Geolocator.distanceBetween(
            _userPosition!.latitude,

            _userPosition!.longitude,

            lat,

            lon,
          );

          w['computedDistance'] = dist.toString();
        } else {
          w['computedDistance'] = '9999999';
        }
      }
    }

    // ----------------------------------------------------------------------------

    // 4. FIND THE NEAREST WALL

    // ----------------------------------------------------------------------------

    if (_userPosition != null) {
      double minDistance = double.infinity;

      String? nearestWall;

      for (final w in data) {
        final dist = double.tryParse(w['computedDistance'] ?? '9999999')!;

        if (dist < minDistance) {
          minDistance = dist;

          nearestWall = w['appName'];
        }
      }

      _highlightWall = nearestWall; // <-- highlight only, do NOT auto-select
    }

    // ----------------------------------------------------------------------------

    // 5. SORT WALLS ALPHABETICALLY (EXCEPT THE NEAREST ONE)

    // ----------------------------------------------------------------------------

    data.sort((a, b) => (a['userName'] ?? '').compareTo(b['userName'] ?? ''));

    // ----------------------------------------------------------------------------

    // 6. MOVE NEAREST WALL TO TOP

    // ----------------------------------------------------------------------------

    if (_highlightWall != null) {
      final nearest = data.firstWhere(
        (w) => w['appName'] == _highlightWall,

        orElse: () => {},
      );

      data.removeWhere((w) => w['appName'] == _highlightWall);

      data.insert(0, nearest);
    }

    // ----------------------------------------------------------------------------

    // 7. SET STATE → update dropdown list

    // ----------------------------------------------------------------------------

    setState(() {
      walls = data;
    });

    // ----------------------------------------------------------------------------

    // 8. CACHE

    // ----------------------------------------------------------------------------

    try {
      await _prefs?.setStringList(
        'walls_cache',

        data.map((w) => jsonEncode(w)).toList(),
      );
    } catch (e) {
      debugPrint("⚠️ Failed to cache walls: $e");
    }
  }

  /// ✅ Load last wall from prefs

  Future<void> _loadLastWall() async {
    final savedWall = _prefs?.getString('lastSelectedWall');

    if (savedWall == null || savedWall.isEmpty) return;

    try {
      final wallData = jsonDecode(savedWall) as Map<String, dynamic>;

      final wallId = wallData['appName'] as String?;

      if (wallId == null || wallId.isEmpty) return;

      final wallStillExists = walls.any((w) => w['appName'] == wallId);

      if (!wallStillExists) {
        debugPrint(
          "⚠️ Saved wall '$wallId' not found. Clearing lastSelectedWall.",
        );

        await _prefs?.remove('lastSelectedWall');

        return;
      }

      await _enterWall(wallId);
    } catch (e) {
      debugPrint("⚠️ Failed to load saved wall: $e");

      await _prefs?.remove('lastSelectedWall');
    }
  }

  /// ✅ Save last wall to prefs

  Future<void> _saveLastWall(String wall) async {
    final wallData = _findWall(wall);

    if (wallData == null) {
      debugPrint("⚠️ Tried to save wall '$wall' but not found in list");

      return;
    }

    try {
      final wallJson = jsonEncode(wallData);

      await _prefs?.setString('lastSelectedWall', wallJson);

      setState(() => lastWall = wall);

      debugPrint("💾 Saved wall to prefs: $wallJson");
    } catch (e) {
      debugPrint("⚠️ Save last wall failed: $e");
    }
  }

  Future<void> _getUserLocation() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        if (!mounted) return;

        setState(() => _locationDenied = true);

        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;

        setState(() => _locationDenied = true);

        return;
      }

      final pos = await Geolocator.getCurrentPosition();

      if (!mounted) return;

      setState(() {
        _userPosition = pos;

        _locationDenied = false;
      });
    } catch (e) {
      debugPrint("⚠️ Location error: $e");

      if (!mounted) return;

      setState(() => _locationDenied = true);
    }
  }

  Future<void> _tryFetchOrCacheWallAssets(String wallId) async {
    final files = [
      {"remote": "/$wallId/Settings", "local": "Settings"},

      {"remote": "/$wallId/wall.png", "local": "wall.png"},

      {"remote": "/$wallId/holdlist.csv", "local": "holdlist.csv"},

      {"remote": "/$wallId/dicholdlist.txt", "local": "dicholdlist.txt"},

      {"remote": "/$wallId/MirrorDic.txt", "local": "MirrorDic.txt"},
    ];

    for (final f in files) {
      final remotePath = f["remote"]!;

      final localFilename = f["local"]!;

      final localFile = await _getLocalWallFile(wallId, localFilename);

      try {
        // Check Dropbox's revision number.

        // This does NOT download the actual file.

        final needsUpdate = await dropboxFileService.cachedFileNeedsUpdate(
          remotePath,

          localFile,
        );

        if (!needsUpdate) {
          debugPrint("✅ $localFilename unchanged - using local cache");

          continue;
        }

        // File is missing, has changed, or does not yet have

        // a locally stored Dropbox revision.

        debugPrint("⬇️ $localFilename is new or changed - downloading...");

        await dropboxFileService.downloadAndCacheFile(
          wallId,

          remotePath,

          localFilename,
        );

        debugPrint("✅ $localFilename updated from Dropbox");
      } catch (e) {
        // If Dropbox/internet fails but we already have the file,

        // simply continue using the cached copy.

        if (await localFile.exists()) {
          debugPrint(
            "⚠️ Couldn't check $localFilename: $e "
            "- using existing local copy",
          );
        } else {
          debugPrint(
            "❌ $localFilename unavailable locally "
            "and couldn't download it: $e",
          );
        }
      }
    }
  }

  Future<List<String>> _loadSuperusers(String wallId) async {
    try {
      final file = await _getLocalWallFile(wallId, "Settings");

      if (!await file.exists()) return [];

      final lines = await file.readAsLines();

      // 👇 adjust index if needed, in your example the superuser line was near the bottom

      // here we take the first line that contains commas and no "hold"

      // Superusers are always on line 17 of the Settings file
      final superuserLine = lines.length > 16 ? lines[16] : "";

      if (superuserLine.isEmpty) return [];

      return superuserLine
          .split(",")
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint("⚠️ Failed to parse superusers for $wallId: $e");

      return [];
    }
  }

  /// ✅ Enter wall (sequential loading with overlay)

  // Open a Wall News problem using the same loaded board data as Load Problems.

  Future<void> _openNewsProblem(String wallId, String problemName) async {
    if (_findWall(wallId) == null) return;

    try {
      // News may refer to another angle at this centre. Load its assets and

      // problem provider first so the detail page receives the correct board.

      if (selectedWall != wallId) {
        await _enterWall(wallId);
      } else {
        final provider = context.read<ProblemsProvider>();

        if (!provider.hasLoaded || provider.loadedWallId != wallId) {
          await provider.load(
            wallId,

            context.read<ApiService>(),

            context.read<AuthState>().username ?? 'guest',
          );
        }
      }

      if (!mounted) return;

      final provider = context.read<ProblemsProvider>();

      final problems = provider.allProblems;

      final target = problemName.trim().toLowerCase();

      final index = problems.indexWhere(
        (p) => (p['name'] ?? '').toString().trim().toLowerCase() == target,
      );

      if (index < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Problem "$problemName" is no longer on this board.'),
          ),
        );

        return;
      }

      await Navigator.push(
        context,

        MaterialPageRoute(
          builder: (_) => ProblemDetailPage(
            wallId: wallId,

            problem: problems[index],

            problems: problems,

            initialIndex: index,

            numRows: provider.numRows,

            numCols: provider.numCols,

            gradeMode: provider.gradeMode,

            superusers: _wallSuperusers[wallId] ?? [],
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Unable to open problem: $e')));
    }
  }

  Future<void> _openNewsList(
    String title,

    String wallId,

    List<String> problemNames,
  ) async {
    if (_findWall(wallId) == null) return;

    try {
      if (selectedWall != wallId) {
        await _enterWall(wallId);
      } else {
        final provider = context.read<ProblemsProvider>();

        if (!provider.hasLoaded || provider.loadedWallId != wallId) {
          await provider.load(
            wallId,

            context.read<ApiService>(),

            context.read<AuthState>().username ?? 'guest',
          );
        }
      }

      if (!mounted) return;

      await Navigator.push(
        context,

        MaterialPageRoute(
          builder: (_) => LoadProblemsPage(
            wallId: wallId,

            superusers: _wallSuperusers[wallId] ?? [],

            newsTitle: title,

            newsProblemNames: problemNames,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Unable to open news list: $e')));
    }
  }

  Future<void> _enterWall(String wall, {bool forceRefresh = false}) async {
    setState(() {
      _isLoadingWall = true;

      _loadingMessage = "📋 Loading wall info...";
    });

    await _saveLastWall(wall);

    setState(() => selectedWall = wall);

    final wallData = _findWall(wall);

    if (wallData != null) {
      final lat = double.tryParse(wallData['lat'] ?? '');

      final lon = double.tryParse(wallData['lon'] ?? '');

      if (lat != null && lon != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;

          _mapController.move(LatLng(lat, lon), 14.0);
        });
      }

      final activeFlag = int.tryParse(wallData['active'] ?? '0') ?? 0;

      if (activeFlag == 1 || activeFlag == 2) {
        ProblemUpdaterService.instance.connect();
      } else {
        ProblemUpdaterService.instance.disconnect();
      }
    }

    final api = context.read<ApiService>();

    final auth = context.read<AuthState>();

    final provider = context.read<ProblemsProvider>();

    // Step 1: Info

    setState(() => _loadingMessage = "📋 Loading wall info...");

    await Future.wait([
      _tryFetchOrCacheTicks(api, wall),

      _tryFetchOrCacheLikes(api, wall),

      _tryFetchOrCacheSessions(api, wall),
    ]);

    // Step 2: Assets

    setState(() => _loadingMessage = "🖼️ Loading wall image...");

    await _tryFetchOrCacheWallAssets(wall);

    if (forceRefresh) {
      for (final name in const [
        'Settings',

        'wall.png',

        'holdlist.csv',

        'dicholdlist.txt',

        'MirrorDic.txt',
      ]) {
        final file = await _getLocalWallFile(wall, name);

        if (!await file.exists()) {
          throw Exception('Could not download $name for $wall');
        }
      }
    }

    // Step 3: Test file

    setState(() => _loadingMessage = "✅ Finalizing...");

    await _refreshTestFile(wall);

    await provider.load(
      wall,

      api,

      auth.username ?? "guest",

      forceRefresh: forceRefresh,
    );

    // Step 4: Draft check

    final hasDrafts = await _hasDrafts(wall);

    debugPrint("📂 Drafts check for $wall => $hasDrafts");

    if (!mounted) return;

    setState(() {
      _hasWallDrafts = hasDrafts;

      _isLoadingWall = false;
    });

    // ✅ keep old entries, only update this wall

    final superusers = await _loadSuperusers(wall);
    // 🔍 DEBUG: Show which superusers were found
    debugPrint("======================================");
    debugPrint("🔐 WALL: $wall");
    debugPrint("🔐 SUPERUSERS FOUND: $superusers");
    debugPrint("🔐 CURRENT USER: ${auth.username}");
    debugPrint("🔐 IS WALL SUPERUSER: ${superusers.contains(auth.username)}");
    debugPrint("======================================");
    setState(() {
      _wallSuperusers[wall] = superusers;
    });
  }

  Future<void> _refreshTestFile(String wallId) async {
    try {
      final auth = context.read<AuthState>();

      final username = auth.username ?? "guest";

      final raw = await context.read<ApiService>().getWallTestFile(
        wallId,

        username,
      );

      final testFile = await _getLocalWallFile(wallId, 'test.csv');

      await testFile.writeAsString(raw);

      await _prefs?.setString('test_$wallId', raw);
    } catch (e) {
      final testFile = await _getLocalWallFile(wallId, 'test.csv');

      if (await testFile.exists()) {
        try {
          final raw = await testFile.readAsString();

          await _prefs?.setString('test_$wallId', raw);
        } catch (_) {}
      }
    }
  }

  Future<void> _tryFetchOrCacheTicks(ApiService api, String wallId) async {
    try {
      final ticks = await api
          .getWallTicks(wallId)
          .timeout(const Duration(seconds: 10));

      await _prefs?.setString('ticks_$wallId', jsonEncode(ticks));
    } catch (e) {
      debugPrint("⚠️ Ticks error: $e");
    }
  }

  Future<void> _tryFetchOrCacheLikes(ApiService api, String wallId) async {
    try {
      final auth = context.read<AuthState>();

      final username = auth.username ?? "guest";

      final likesResponse = await api
          .getWallLikes(wallId, username)
          .timeout(const Duration(seconds: 10));

      final aggregated = (likesResponse['aggregated'] as List? ?? [])
          .cast<Map<String, dynamic>>();

      final userLikes = likesResponse['user'] as Map? ?? {};

      await _prefs?.setString(
        'likes_$wallId',

        jsonEncode({"aggregated": aggregated, "user": userLikes}),
      );
    } catch (e) {
      debugPrint("⚠️ Likes error: $e");
    }
  }

  Future<void> _tryFetchOrCacheSessions(ApiService api, String wallId) async {
    if (!mounted) return;

    setState(() => _loadingSessions = true);

    try {
      final auth = context.read<AuthState>();

      final username = auth.username ?? "guest";

      final rawSessions = await api
          .getSessions(wallId, username)
          .timeout(const Duration(seconds: 10));

      final sessions = rawSessions
          .map<Session>((s) => Session.fromJson(s))
          .toList();

      if (mounted) setState(() => _sessions = sessions);
    } catch (e) {
      debugPrint("⚠️ Sessions error: $e");
    } finally {
      if (mounted) setState(() => _loadingSessions = false);
    }
  }

  @override
  void _onWallNewsExpansionChanged(bool expanded) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageScrollController.hasClients) return;
      if (!expanded) {
        _pageScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
        );
      } else {
        final target = _wallNewsAnchorKey.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeInOut,
            alignment: 0.0,
          );
        }
      }
    });
  }

  Widget build(BuildContext context) {
    final auth = context.watch<AuthState>();

    final nearbyBoards = selectedWall == null
        ? <Map<String, String>>[]
        : _boardsNearWall(selectedWall!);

    final showBoardSelector = nearbyBoards.length > 1;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: Text(
              selectedWall == null
                  ? "Select a Wall"
                  : "${_findWall(selectedWall!)?['userName'] ?? 'Unknown Wall'} Selected",
            ),

            actions: [
              IconButton(
                tooltip: "Log out",

                icon: const Icon(Icons.logout),

                onPressed: () async {
                  await auth.logout();

                  if (!mounted) return;

                  Navigator.pushReplacement(
                    context,

                    MaterialPageRoute(builder: (_) => const LoginPage()),
                  );
                },
              ),
            ],
          ),

          body: SafeArea(
            child: SingleChildScrollView(
              controller: _pageScrollController,

              child: Padding(
                padding: const EdgeInsets.all(16),

                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,

                  children: [
                    if (walls.isEmpty)
                      const Center(child: CircularProgressIndicator())
                    else
                      Container(
                        constraints: const BoxConstraints(
                          minHeight: 56,

                          maxHeight: 70,
                        ),

                        child: DropdownButtonHideUnderline(
                          child: DropdownButton2<String>(
                            isExpanded: true,

                            hint: const Text('Select a wall'),

                            // ----------------------------------------------------------------------

                            // 🔍 Search logic (unchanged)

                            // ----------------------------------------------------------------------
                            dropdownSearchData: DropdownSearchData(
                              searchController: _searchController,

                              searchInnerWidgetHeight: 60,

                              searchInnerWidget: Padding(
                                padding: const EdgeInsets.all(8),

                                child: TextField(
                                  controller: _searchController,

                                  decoration: const InputDecoration(
                                    hintText: 'Search walls...',

                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),

                              searchMatchFn: (item, searchValue) {
                                final wall = walls.firstWhere(
                                  (w) => w['appName'] == item.value,

                                  orElse: () => {},
                                );

                                return (wall['userName'] ?? "")
                                        .toLowerCase()
                                        .contains(searchValue.toLowerCase()) ||
                                    (wall['appName'] ?? "")
                                        .toLowerCase()
                                        .contains(searchValue.toLowerCase());
                              },
                            ),

                            // ----------------------------------------------------------------------

                            // 🎨 Dropdown styling (unchanged)

                            // ----------------------------------------------------------------------
                            dropdownStyleData: const DropdownStyleData(
                              useSafeArea: true,

                              elevation: 8,
                            ),

                            menuItemStyleData: const MenuItemStyleData(
                              height: 48,
                            ),

                            buttonStyleData: const ButtonStyleData(
                              padding: EdgeInsets.symmetric(horizontal: 12),

                              decoration: BoxDecoration(
                                color: Colors.white,

                                borderRadius: BorderRadius.all(
                                  Radius.circular(8),
                                ),

                                border: Border.fromBorderSide(
                                  BorderSide(color: Colors.grey),
                                ),
                              ),
                            ),

                            // ----------------------------------------------------------------------

                            // 📌 WALL LIST ITEMS (THIS IS THE PART YOU WANTED!)

                            // ----------------------------------------------------------------------
                            items: _buildWallDropdownItems(),

                            onChanged: (value) {
                              if (value != null) _enterWall(value.trim());
                            },
                          ),
                        ),
                      ),

                    const SizedBox(height: 16),

                    if (_userPosition != null || selectedWall != null) ...[
                      _buildMap(),

                      const SizedBox(height: 24),
                    ] else if (_locationDenied) ...[
                      Container(
                        height: MediaQuery.of(context).size.height / 3,

                        alignment: Alignment.center,

                        child: const Text(
                          "Location permission denied.\nEnable it to see nearby walls on the map.",

                          textAlign: TextAlign.center,
                        ),
                      ),

                      const SizedBox(height: 24),
                    ] else ...[
                      const SizedBox(
                        height: 120,

                        child: Center(child: CircularProgressIndicator()),
                      ),

                      const SizedBox(height: 24),
                    ],

                    if (selectedWall != null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,

                        children: [
                          _menuButton(
                            label: "Load Problems",

                            onPressed: () {
                              Navigator.push(
                                context,

                                MaterialPageRoute(
                                  builder: (_) => LoadProblemsPage(
                                    wallId: selectedWall!,

                                    superusers:
                                        _wallSuperusers[selectedWall!] ?? [],
                                  ),
                                ),
                              );
                            },
                          ),

                          const SizedBox(height: 16),

                          // Only for logged-in users
                          if (!auth.isGuest) ...[
                            // ✅ Create Problem
                            _menuButton(
                              label: "Create Problem",

                              onPressed: () async {
                                final changed = await Navigator.push<bool>(
                                  context,

                                  MaterialPageRoute(
                                    builder: (_) => CreateProblemPage(
                                      wallId: selectedWall!,

                                      superusers:
                                          _wallSuperusers[selectedWall!] ?? [],
                                    ),
                                  ),
                                );

                                if (changed == true && mounted) {
                                  final api = context.read<ApiService>();

                                  final auth = context.read<AuthState>();

                                  final provider = context
                                      .read<ProblemsProvider>();

                                  await provider.load(
                                    selectedWall!,

                                    api,

                                    auth.username ?? "guest",

                                    forceRefresh: true,
                                  );

                                  if (!mounted) return;

                                  Navigator.push(
                                    context,

                                    MaterialPageRoute(
                                      builder: (_) => LoadProblemsPage(
                                        wallId: selectedWall!,

                                        superusers:
                                            _wallSuperusers[selectedWall!] ??
                                            [],
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),

                            const SizedBox(height: 16),

                            if (_hasWallDrafts) ...[
                              _menuButton(
                                label: "Draft Problems",

                                onPressed: () async {
                                  final dir =
                                      await getApplicationDocumentsDirectory();

                                  final draftFile = File(
                                    "${dir.path}/${selectedWall!}_drafts.csv",
                                  );

                                  if (!await draftFile.exists() ||
                                      (await draftFile.readAsLines()).isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          "No draft problems found.",
                                        ),
                                      ),
                                    );

                                    return;
                                  }

                                  Navigator.push(
                                    context,

                                    MaterialPageRoute(
                                      builder: (_) => LoadProblemsPage(
                                        wallId: selectedWall!,

                                        isDraftMode: true,
                                      ),
                                    ),
                                  );
                                },
                              ),

                              const SizedBox(height: 16),
                            ],

                            _menuButton(
                              label: "Log Book",

                              onPressed: () {
                                final nearbyBoards = _boardsNearWall(
                                  selectedWall!,
                                );

                                final centreWallIds = nearbyBoards
                                    .map((w) => w['appName']!)
                                    .toList();

                                Navigator.push(
                                  context,

                                  MaterialPageRoute(
                                    builder: (_) => LogBookAndLeaderboardPage(
                                      wallId: selectedWall!,

                                      centreWallIds: centreWallIds,
                                    ),
                                  ),
                                );
                              },
                            ),

                            const SizedBox(height: 16),
                          ] else ...[
                            // Optional hint for guest users
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),

                              child: Text(
                                "Logbook, Drafts, and Create features require login.",

                                textAlign: TextAlign.center,

                                style: TextStyle(color: Colors.grey[600]),
                              ),
                            ),
                          ],

                          // Wall News: collapsible, no navigation required.
                          if (selectedWall != null) ...[
                            KeyedSubtree(
                              key: _wallNewsAnchorKey,
                              child: WallNewsWidget(
                                key: ValueKey(
                                  'news_${selectedWall}_${auth.username}',
                                ),

                                wallIds: _boardsNearWall(selectedWall!)
                                    .map((w) => w['appName'])
                                    .whereType<String>()
                                    .toList(),

                                username: auth.username ?? 'guest',

                                api: context.read<ApiService>(),

                                onOpenProblem: _openNewsProblem,

                                currentWallId: selectedWall!,

                                onViewAll: _openNewsList,
                                onExpansionChanged: _onWallNewsExpansionChanged,
                              ),
                            ),

                            const SizedBox(height: 16),
                          ],

                          // Always visible
                          _menuButton(
                            label: "Settings",

                            onPressed: () async {
                              final wallId = selectedWall!;

                              final refreshed = await Navigator.push<bool>(
                                context,

                                MaterialPageRoute(
                                  builder: (_) => SettingsPage(
                                    wallId: wallId,

                                    superusers: _wallSuperusers[wallId] ?? [],
                                  ),
                                ),
                              );

                              if (refreshed == true && mounted) {
                                try {
                                  await _enterWall(wallId, forceRefresh: true);
                                } catch (e) {
                                  if (mounted) {
                                    setState(() => _isLoadingWall = false);

                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Wall reload failed: $e'),
                                      ),
                                    );
                                  }
                                }
                              }
                            },
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // ✅ Loading overlay

        // ✅ Loading overlay
        if (_isLoadingWall)
          AnimatedOpacity(
            opacity: _isLoadingWall ? 1.0 : 0.0,

            duration: const Duration(milliseconds: 300),

            child: Container(
              color: Colors.black54,

              child: Center(
                child: AnimatedScale(
                  scale: _isLoadingWall ? 1.0 : 0.8,

                  duration: const Duration(milliseconds: 300),

                  curve: Curves.easeOutBack,

                  child: Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),

                    elevation: 10,

                    margin: const EdgeInsets.all(32),

                    child: Padding(
                      padding: const EdgeInsets.all(28),

                      child: Column(
                        mainAxisSize: MainAxisSize.min,

                        children: [
                          const CircularProgressIndicator(),

                          const SizedBox(height: 20),

                          Text(
                            _loadingMessage,

                            textAlign: TextAlign.center,

                            style: const TextStyle(
                              fontSize: 18,

                              fontWeight: FontWeight.w600,
                            ),
                          ),

                          const SizedBox(height: 20),

                          // ✅ Cancel button
                          ElevatedButton.icon(
                            icon: const Icon(Icons.close),

                            label: const Text("Cancel"),

                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red,

                              foregroundColor: Colors.white,

                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,

                                vertical: 12,
                              ),
                            ),

                            onPressed: () {
                              setState(() {
                                _isLoadingWall = false;
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
