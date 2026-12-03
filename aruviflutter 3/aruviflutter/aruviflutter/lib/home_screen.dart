import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'tabs/home_all_tab.dart';
import 'tabs/home_artist_tab.dart';
import 'tabs/home_devotional_tab.dart';
import 'tabs/dynamic_tab.dart';

import 'dart:convert';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'models/top_nav_item.dart';
import 'scanner_screen.dart';
import 'color_utils.dart';
import 'services/user_profile_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  /// Notifies HomeScreen immediately whenever MainActivity or SplashScreen refreshes menu items.
  static final ValueNotifier<int> menuRefreshNotifier = ValueNotifier<int>(0);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin, WidgetsBindingObserver {
  TabController? _tabController;

  List<TopNavItem> _tabs = [
    TopNavItem(topmenuId: 1, topmenuName: 'All'),
    TopNavItem(topmenuId: 2, topmenuName: 'Artist'),
  ];
  int _selectedIndex = 0;
  bool _isLoading = false;
  String _userName = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HomeScreen.menuRefreshNotifier.addListener(_onExternalMenuRefresh);
    _rebuildTabController(0);
    _loadTabsAndSyncFromBackend();
    _loadUser();
  }

  void _onExternalMenuRefresh() {
    if (mounted) {
      _loadCachedTabs();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _fetchFreshTabsFromBackend();
    }
  }

  void _rebuildTabController(int initialIndex) {
    final safeIndex = _tabs.isEmpty ? 0 : initialIndex.clamp(0, _tabs.length - 1);
    _selectedIndex = safeIndex;
    _tabController?.dispose();
    _tabController = TabController(
      length: _tabs.length,
      initialIndex: safeIndex,
      vsync: this,
    );
    _tabController!.addListener(() {
      if (!_tabController!.indexIsChanging && mounted) {
        setState(() {
          _selectedIndex = _tabController!.index;
        });
      }
    });
  }

  void _applyTabsIfChanged(List<TopNavItem> nextTabs) {
    final activeTabs = nextTabs
        .where((t) => t.topmenuName.trim().isNotEmpty && (t.isActive ?? true))
        .toList();
    if (activeTabs.isEmpty || !mounted) return;

    final currentKey = _tabs.map((t) => '${t.topmenuId}:${t.topmenuName}').join('|');
    final nextKey = activeTabs.map((t) => '${t.topmenuId}:${t.topmenuName}').join('|');
    if (currentKey == nextKey) return;

    final prevSelectedName = (_selectedIndex >= 0 && _selectedIndex < _tabs.length)
        ? _tabs[_selectedIndex].topmenuName.trim().toLowerCase()
        : '';
    int nextIndex = activeTabs.indexWhere(
      (t) => t.topmenuName.trim().toLowerCase() == prevSelectedName,
    );
    if (nextIndex < 0) nextIndex = 0;

    setState(() {
      _tabs = activeTabs;
      _rebuildTabController(nextIndex);
    });
  }

  Future<void> _loadUser() async {
    await UserProfileService().loadFromPrefs();
    if (!mounted) return;
    setState(() {
      _userName = UserProfileService().userName;
    });
    await UserProfileService().syncFromBackend();
    if (!mounted) return;
    setState(() {
      _userName = UserProfileService().userName;
    });
  }

  Future<void> _loadCachedTabs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final topNavJson = prefs.getString('top_navigation');
      if (topNavJson != null && topNavJson.isNotEmpty) {
        final List<dynamic> parsed = json.decode(topNavJson);
        final loadedTabs = parsed
            .whereType<Map>()
            .map((e) => TopNavItem.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _applyTabsIfChanged(loadedTabs);
      }
    } catch (e) {
      debugPrint('Error loading cached tabs: $e');
    }
  }

  Future<void> _fetchFreshTabsFromBackend() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      final headers = <String, String>{};
      if (token.isNotEmpty) {
        headers['Authorization'] = token.startsWith('Bearer ') ? token : 'Bearer $token';
      }
      final response = await http.post(
        Uri.parse('http://aruvi.thirai.net/api/secure/appMenuList'),
        headers: headers,
      ).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data is Map && data['status'] == true && data['topMenu'] is List) {
          final topList = data['topMenu'] as List;
          await prefs.setString('top_navigation', json.encode(topList));
          final loadedTabs = topList
              .whereType<Map>()
              .map((e) => TopNavItem.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          _applyTabsIfChanged(loadedTabs);
        }
      }
    } catch (e) {
      debugPrint('Error fetching fresh top menu tabs: $e');
    }
  }

  Future<void> _loadTabsAndSyncFromBackend() async {
    await _loadCachedTabs();
    await _fetchFreshTabsFromBackend();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HomeScreen.menuRefreshNotifier.removeListener(_onExternalMenuRefresh);
    _tabController?.dispose();
    super.dispose();
  }


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        toolbarHeight: 60,
        titleSpacing: 16,
        automaticallyImplyLeading: false,
        title: Row(
          children: [
            // Profile Icon
            GestureDetector(
              onTap: () {
                context.findRootAncestorStateOfType<ScaffoldState>()?.openDrawer();
              },
              child: AnimatedBuilder(
                animation: UserProfileService(),
                builder: (context, _) {
                  final profile = UserProfileService();
                  final displayName = profile.isLoaded ? profile.userName : _userName;
                  final displayImage = profile.userImage;
                  return CircleAvatar(
                    radius: 16,
                    backgroundColor: getAvatarColor(displayName),
                    backgroundImage: displayImage.isNotEmpty
                        ? CachedNetworkImageProvider(displayImage)
                        : null,
                    child: displayImage.isEmpty
                        ? Text(
                            displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          )
                        : null,
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            
            // Tabs List
            Expanded(
              child: SizedBox(
                height: 32,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _tabs.length,
                  itemBuilder: (context, index) {
                    bool isSelected = _selectedIndex == index;
                    return GestureDetector(
                      onTap: () {
                        _tabController?.animateTo(index);
                        setState(() {
                          _selectedIndex = index;
                        });
                      },
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0xFFEB1C24) : const Color(0xFF2A2A2A),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _tabs[index].topmenuName,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFEB1C24)))
          : TabBarView(
              controller: _tabController,
              children: _tabs.map((tab) {
                final tabName = tab.topmenuName.trim().toLowerCase();
                final cleanEndpointType = tabName.replaceAll(RegExp(r'\s+'), '');
                if (tabName == 'all') {
                  return const HomeAllTab();
                } else if (tabName == 'artist' || tabName == 'artists') {
                  return const HomeArtistTab();
                } else if (tabName == 'divotional' || tabName == 'devotional') {
                  return const HomeDevotionalTab();
                } else {
                  return DynamicTab(
                    key: ValueKey('dynamic_tab_$cleanEndpointType'),
                    endpoint: 'http://aruvi.thirai.net/api/content/$cleanEndpointType',
                  );
                }
              }).toList(),
            ),
    );
  }
}
