import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'custom_drawer.dart';
import 'mini_player.dart';
import 'bottom_sheet_player.dart';
import 'services/audio_service.dart';
import 'widgets/add_to_playlist_sheet.dart';
import 'widgets/voice_search_sheet.dart';
import 'services/voice_command_service.dart';
import 'services/search_trigger_service.dart';
import 'home_screen.dart';
import 'search_screen.dart';
import 'library_screen.dart';
import 'podcast_screen.dart';
import 'create_playlist_screen.dart';
import 'select_songs_screen.dart';
import 'custom_playlists_screen.dart';
import 'services/database_service.dart';
import 'services/deep_link_service.dart';
import 'blend_screen.dart';
import 'collaborative_playlists_screen.dart';

class MainActivity extends StatefulWidget {
  const MainActivity({super.key});

  /// Global notifier to hide bottom navigation bar and mini player
  /// when full-screen sub-pages (e.g. ChatBotScreen) are active.
  static final ValueNotifier<bool> hideBottomNavAndPlayer = ValueNotifier<bool>(false);

  @override
  State<MainActivity> createState() => _MainActivityState();
}

class _MainActivityState extends State<MainActivity> with WidgetsBindingObserver {
  static final AnimationStyle _smoothSheetAnimation = AnimationStyle(
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey _createButtonAnchorKey = GlobalKey();
  final GlobalKey _bottomAreaKey = GlobalKey();

  // Navigation State
  int _currentIndex = 0;
  final List<int> _tabHistory = [0]; // Tracks visited tabs for back navigation
  List<dynamic> _bottomNavItems = [
    {"bottommenuName": "Home"},
    {"bottommenuName": "Search"},
    {"bottommenuName": "Library"}
  ];
  bool _isLoadingNav = false;

  // Stable navigator keys keyed by tab name so they never get cleared or destroyed
  final Map<String, GlobalKey<NavigatorState>> _tabNavKeys = {};

  GlobalKey<NavigatorState> _getNavigatorKey(String tabName) {
    return _tabNavKeys.putIfAbsent(
      tabName.toLowerCase().trim(),
      () => GlobalKey<NavigatorState>(),
    );
  }

  GlobalKey<NavigatorState>? _getCurrentNavigatorKey() {
    if (_currentIndex >= 0 && _currentIndex < _bottomNavItems.length) {
      final name = _bottomNavItems[_currentIndex]['bottommenuName'].toString();
      return _getNavigatorKey(name);
    }
    return null;
  }

  // Connectivity State
  bool _isOffline = false;
  late StreamSubscription<List<ConnectivityResult>> _connectivitySubscription;

  // Player State
  bool _showMiniPlayer = true; // Set to true to show it by default for UI testing

  @override
  void initState() {
    super.initState();
    _initConnectivity();
    _fetchNavigationMenu();
    DeepLinkService().setAppReady(true);
    WidgetsBinding.instance.addObserver(this);
    _setupVoiceCommands();
  }

  void _initConnectivity() {
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      bool isOffline = results.contains(ConnectivityResult.none) || results.isEmpty;
      if (_isOffline != isOffline) {
        setState(() {
          _isOffline = isOffline;
        });
      }
    });
  }

  Future<void> _fetchNavigationMenu() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bottomNavJson = prefs.getString('bottom_navigation');

      if (bottomNavJson != null && bottomNavJson.isNotEmpty) {
        final List<dynamic> parsed = json.decode(bottomNavJson);
        setState(() {
          _bottomNavItems = parsed;
          _isLoadingNav = false;
        });
        return;
      }

      // If cache is empty, fetch from API
      final token = prefs.getString('access_token') ?? '';
      if (token.isNotEmpty) {
        final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
        final response = await http.post(
          Uri.parse('http://aruvi.thirai.net/api/secure/appMenuList'),
          headers: {'Authorization': authHeader},
        ).timeout(const Duration(seconds: 5));

        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          if (data['status'] == true) {
            final topMenuJson = json.encode(data['topMenu']);
            final bottomMenuJson = json.encode(data['bottomMenu']);
            await prefs.setString('top_navigation', topMenuJson);
            await prefs.setString('bottom_navigation', bottomMenuJson);

            final List<dynamic> parsed = data['bottomMenu'];
            setState(() {
              _bottomNavItems = parsed;
              _isLoadingNav = false;
            });
            return;
          }
        }
      }
    } catch (e) {
      debugPrint('Error loading bottom navigation: $e');
    }

    // Fallback if no cached data and API fails
    setState(() {
      _bottomNavItems = [
        {"bottommenuName": "Home"},
        {"bottommenuName": "Search"},
        {"bottommenuName": "Library"}
      ];
      _isLoadingNav = false;
    });
  }

    @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySubscription.cancel();
    DeepLinkService().setAppReady(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    final isForeground = (state == AppLifecycleState.resumed);
    VoiceCommandService().setAppForegroundState(isForeground);
  }

  void _setupVoiceCommands() {
    final voiceService = VoiceCommandService();

    voiceService.onOpenMicRequested = () async {
      final String? query = await VoiceSearchSheet.show(context);
      voiceService.resumeFromTemporaryPause();
      if (query == '__playback_action_handled__') {
        debugPrint('[ARUVI_VOICE] Playback action handled from VoiceSearchSheet.');
        return;
      }
      if (query != null && query.trim().isNotEmpty) {
        _switchToSearchTab(query: query.trim());
      }
    };

    voiceService.onSearchRequested = (query) {
      _switchToSearchTab(query: query);
    };

    voiceService.onHomeRequested = () {
      _switchToHomeTab();
    };

    voiceService.onLibraryRequested = () {
      _switchToLibraryTab();
    };

    voiceService.init();
  }

  void _switchToSearchTab({String? query}) {
    final searchIndex = _bottomNavItems.indexWhere(
      (item) => item['bottommenuName'].toString().toLowerCase().trim() == 'search',
    );
    if (searchIndex != -1) {
      if (_currentIndex != searchIndex) {
        setState(() {
          _tabHistory.remove(searchIndex);
          _tabHistory.add(searchIndex);
          _currentIndex = searchIndex;
        });
      }
      if (query != null && query.trim().isNotEmpty) {
        SearchTriggerService.instance.triggerSearch(query.trim());
      }
    }
  }

  void _switchToHomeTab() {
    final homeIndex = _bottomNavItems.indexWhere(
      (item) => item['bottommenuName'].toString().toLowerCase().trim() == 'home',
    );
    if (homeIndex != -1 && _currentIndex != homeIndex) {
      setState(() {
        _tabHistory.remove(homeIndex);
        _tabHistory.add(homeIndex);
        _currentIndex = homeIndex;
      });
    }
  }

  void _switchToLibraryTab() {
    final libIndex = _bottomNavItems.indexWhere(
      (item) => item['bottommenuName'].toString().toLowerCase().trim() == 'library',
    );
    if (libIndex != -1 && _currentIndex != libIndex) {
      setState(() {
        _tabHistory.remove(libIndex);
        _tabHistory.add(libIndex);
        _currentIndex = libIndex;
      });
    }
  }

  Widget _buildNestedNavigator(int index) {
    if (index >= _bottomNavItems.length) return const SizedBox.shrink();

    String currentTabName = _bottomNavItems[index]['bottommenuName'].toString().toLowerCase().trim();

    return Navigator(
      key: _getNavigatorKey(currentTabName),
      initialRoute: '/',
      onGenerateRoute: (routeSettings) {
        return MaterialPageRoute(
          settings: routeSettings,
          builder: (context) {
            switch (currentTabName) {
              case 'home': return const HomeScreen();
              case 'search': return const SearchScreen();
              case 'library': return const LibraryScreen();
              case 'podcast':
              case 'potcast': return const PodcastScreen();
              default: return const HomeScreen();
            }
          },
        );
      },
    );
  }

  IconData _getIconForTab(String name) {
    switch (name.toLowerCase().trim()) {
      case 'home': return Icons.home;
      case 'search': return Icons.search;
      case 'library': return Icons.library_music;
      case 'podcast':
      case 'potcast': return Icons.podcasts;
      case 'create': return Icons.add_circle_outline;
      default: return Icons.circle;
    }
  }

  void _showCreateBottomSheet(BuildContext parentContext) {
    // Measure the exact global center of the Create (+) icon in the BottomNavigationBar
    Offset? anchorCenter;
    final renderBox = _createButtonAnchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.hasSize) {
      anchorCenter = renderBox.localToGlobal(renderBox.size.center(Offset.zero));
    }

    // Measure the top of the bottom area (MiniPlayer + BottomNavigationBar) so the sheet sits above the MiniPlayer
    double? measuredBottomAreaHeight;
    final bottomAreaBox = _bottomAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (bottomAreaBox != null && bottomAreaBox.hasSize) {
      final topY = bottomAreaBox.localToGlobal(Offset.zero).dy;
      final totalScreenHeight = MediaQuery.of(parentContext).size.height;
      if (topY > 0 && topY < totalScreenHeight) {
        measuredBottomAreaHeight = totalScreenHeight - topY;
      }
    }

    showGeneralDialog(
      context: parentContext,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Create Menu',
      barrierColor: Colors.transparent,
      useRootNavigator: true,
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (BuildContext sheetContext, Animation<double> animation, Animation<double> secondaryAnimation) {
        return const SizedBox.shrink();
      },
      transitionBuilder: (BuildContext sheetContext, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
        final double curved = Curves.easeOutCubic.transform(animation.value);
        final mediaQuery = MediaQuery.of(sheetContext);
        final double screenWidth = mediaQuery.size.width;
        final double screenHeight = mediaQuery.size.height;
        final double bottomInset = mediaQuery.padding.bottom;

        // Bottom navigation bar height (~58px + bottom safe area inset)
        final double bottomNavHeight = 58.0 + (bottomInset > 6.0 ? bottomInset : 6.0);
        final double fallbackMiniPlayerHeight = AudioService().currentSong != null
            ? (58.0 + ((_isOffline || AudioService().isAdPlaying) ? 34.0 : 0.0))
            : 0.0;
        final double bottomAreaHeight = measuredBottomAreaHeight ?? (bottomNavHeight + fallbackMiniPlayerHeight);

        // Exact size of the circle in Icons.add_circle_outline (size: 22 -> circle diameter ~20px)
        const double buttonSize = 20.0;
        final double fallbackCenterX = screenWidth - (screenWidth / (_bottomNavItems.isNotEmpty ? _bottomNavItems.length * 2 : 8));
        final double fallbackCenterY = screenHeight - bottomNavHeight + 17.0;
        final double centerX = anchorCenter?.dx ?? fallbackCenterX;
        final double centerY = anchorCenter?.dy ?? fallbackCenterY;

        return Material(
          type: MaterialType.transparency,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 1. Scrim over screen content above the MiniPlayer (so MiniPlayer & BottomNavigationBar stay visible)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                bottom: bottomAreaHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.pop(sheetContext),
                  child: ColoredBox(
                    color: Colors.black.withOpacity(0.55 * curved),
                  ),
                ),
              ),

              // 2. Tap-to-dismiss area over the MiniPlayer & BottomNavigationBar
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: bottomAreaHeight,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => Navigator.pop(sheetContext),
                  child: const SizedBox.expand(),
                ),
              ),

              // 3. Create Menu Card sliding up directly above the MiniPlayer
              Positioned(
                left: 12,
                right: 12,
                bottom: bottomAreaHeight + 8.0,
                child: Opacity(
                  opacity: curved.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, (1.0 - curved) * 48.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF242424),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.45),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 12),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.white.withOpacity(0.1),
                              radius: 24,
                              child: const Icon(Icons.music_note, color: Colors.white70, size: 26),
                            ),
                            title: const Text('Playlist', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                            subtitle: const Text('Create a playlist with songs', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            onTap: () async {
                              Navigator.pop(sheetContext);
                              final name = await Navigator.push<String>(
                                parentContext,
                                MaterialPageRoute(builder: (context) => const CreatePlaylistScreen()),
                              );
                              if (name != null && name.isNotEmpty) {
                                final playlistId = await DatabaseService().createCustomPlaylist(name);
                                if (parentContext.mounted) {
                                  _getCurrentNavigatorKey()?.currentState?.push(
                                    MaterialPageRoute(
                                      builder: (context) => SelectSongsScreen(
                                        playlistId: playlistId,
                                        playlistName: name,
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                          ),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.white.withOpacity(0.1),
                              radius: 24,
                              child: const Icon(Icons.people_alt, color: Colors.white70, size: 26),
                            ),
                            title: const Text('Collaborative playlist', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                            subtitle: const Text('Create a playlist together with friends', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _getCurrentNavigatorKey()?.currentState?.push(
                                MaterialPageRoute(
                                  builder: (context) => const CollaborativePlaylistsScreen(),
                                ),
                              );
                            },
                          ),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.white.withOpacity(0.1),
                              radius: 24,
                              child: const Icon(Icons.queue_music, color: Colors.white70, size: 26),
                            ),
                            title: const Text('View your playlists', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                            subtitle: const Text('See all your created playlists', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _getCurrentNavigatorKey()?.currentState?.push(
                                MaterialPageRoute(
                                  builder: (context) => const CustomPlaylistsScreen(),
                                ),
                              );
                            },
                          ),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.white.withOpacity(0.1),
                              radius: 24,
                              child: const Icon(Icons.merge_type, color: Colors.white70, size: 26),
                            ),
                            title: const Text('Blend', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                            subtitle: const Text('Combine your friends\' tastes into a playlist', style: TextStyle(color: Colors.white70, fontSize: 13)),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _getCurrentNavigatorKey()?.currentState?.push(
                                MaterialPageRoute(
                                  builder: (context) => const BlendScreen(),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 4. Stationary Create (+) -> Close (x) button anchored at the exact size of the Create tab icon
              Positioned(
                left: centerX - (buttonSize / 2),
                top: centerY - (buttonSize / 2),
                child: GestureDetector(
                  onTap: () => Navigator.pop(sheetContext),
                  child: Container(
                    width: buttonSize,
                    height: buttonSize,
                    decoration: BoxDecoration(
                      color: Color.lerp(const Color(0xFF282828), Colors.white, curved),
                      shape: BoxShape.circle,
                    ),
                    child: Transform.rotate(
                      // Smoothly rotates 45 degrees (pi/4 rad) from '+' into 'x'
                      angle: curved * 0.7853981633974483,
                      child: Icon(
                        Icons.add,
                        color: Color.lerp(Colors.white, Colors.black, curved),
                        size: 15,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (_scaffoldKey.currentState?.isDrawerOpen == true) {
          _scaffoldKey.currentState?.closeDrawer();
          return;
        }

        final NavigatorState? currentNavigator = _getCurrentNavigatorKey()?.currentState;
        if (currentNavigator != null && currentNavigator.canPop()) {
          currentNavigator.pop();
          return;
        }

        // If we can't pop within the tab, go back to previous tab
        if (_tabHistory.length > 1) {
          setState(() {
            _tabHistory.removeLast();
            _currentIndex = _tabHistory.last;
          });
        } else {
          // No more tabs in history, exit the app
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        key: _scaffoldKey,
        extendBody: true,
        backgroundColor: const Color(0xFF121212),
        drawer: const CustomDrawer(),
        drawerEnableOpenDragGesture: false,
        endDrawerEnableOpenDragGesture: false,
        onDrawerChanged: (isOpened) {
          if (isOpened) {
            FocusManager.instance.primaryFocus?.unfocus();
          }
        },
        body: Stack(
          children: [
            _isLoadingNav
                ? const Center(child: CircularProgressIndicator(color: Colors.red))
                : IndexedStack(
                    index: _currentIndex,
                    children: List.generate(
                      _bottomNavItems.length,
                      (index) => _buildNestedNavigator(index),
                    ),
                  ),
            // Floating voice command feedback banner
            AnimatedBuilder(
              animation: VoiceCommandService(),
              builder: (context, _) {
                final message = VoiceCommandService().bannerMessage;
                if (message == null) return const SizedBox.shrink();
                return Positioned(
                  top: MediaQuery.of(context).padding.top + 10,
                  left: 20,
                  right: 20,
                  child: Center(
                    child: Material(
                      type: MaterialType.transparency,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1E1E).withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: const Color(0xFFEB1C24).withValues(alpha: 0.7),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5),
                              blurRadius: 16,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.mic, color: Color(0xFFEB1C24), size: 18),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                message,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        bottomNavigationBar: _isLoadingNav || _bottomNavItems.isEmpty
            ? null
            : ValueListenableBuilder<bool>(
                valueListenable: MainActivity.hideBottomNavAndPlayer,
                builder: (context, hideBottom, child) {
                  if (hideBottom) {
                    return const SizedBox.shrink();
                  }
                  return Column(
                    key: _bottomAreaKey,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Mini Player floating above bottom nav
                      AnimatedBuilder(
                        animation: AudioService(),
                        builder: (context, child) {
                          final audioService = AudioService();
                          if (audioService.currentSong == null || isKeyboardOpen) return const SizedBox.shrink();

                          double progress = 0.0;
                          if (audioService.duration.inMilliseconds > 0) {
                            progress = audioService.position.inMilliseconds / audioService.duration.inMilliseconds;
                          }

                          return MiniPlayer(
                            isOffline: _isOffline,
                            songTitle: audioService.isAdPlaying
                                ? (audioService.currentAd?.adTitle ?? 'Advertisement')
                                : (audioService.currentSong?.audioName ?? 'Unknown'),
                            artistName: audioService.isAdPlaying
                                ? 'Advertisement'
                                : ((audioService.currentSong?.displaySubtitle != null && audioService.currentSong!.displaySubtitle != 'Unknown Artist')
                                    ? audioService.currentSong!.displaySubtitle
                                    : (audioService.currentPlaylistName ?? audioService.currentSong?.categoryName ?? 'Unknown')),
                            imageUrl: audioService.isAdPlaying
                                ? audioService.currentAd?.imageUrl
                                : audioService.currentSong?.imageUrl,
                            isPlaying: audioService.isPlaying,
                            progress: progress,
                            isAdPlaying: audioService.isAdPlaying,
                            onLearnMore: () {
                              if (audioService.currentAd?.redirectUrl != null) {
                                launchUrl(Uri.parse(audioService.currentAd!.redirectUrl));
                              }
                            },
                            onPlayPause: () {
                              audioService.togglePlayPause();
                            },
                            onNext: () {
                              if (!audioService.isAdPlaying) audioService.skipToNext();
                            },
                            onPrevious: () {
                              if (!audioService.isAdPlaying) audioService.skipToPrevious();
                            },
                            onAdd: () {
                              if (!audioService.isAdPlaying && audioService.currentSong != null) {
                                showModalBottomSheet(
                                  context: context,
                                  backgroundColor: Colors.transparent,
                                  isScrollControlled: true,
                                  useRootNavigator: true,
                                  sheetAnimationStyle: _smoothSheetAnimation,
                                  builder: (context) => AddToPlaylistSheet(song: audioService.currentSong!),
                                );
                              }
                            },
                            onTap: () {
                              if (audioService.currentSong != null) {
                                showModalBottomSheet(
                                  context: context,
                                  isScrollControlled: true,
                                  useRootNavigator: true,
                                  useSafeArea: false,
                                  enableDrag: true,
                                  backgroundColor: Colors.transparent,
                                  sheetAnimationStyle: _smoothSheetAnimation,
                                  builder: (context) => BottomSheetPlayer(
                                    currentSong: audioService.currentSong!,
                                  ),
                                );
                              }
                            },
                          );
                        },
                      ),

                      // Spotify-style Transparent Gradient Bottom Navigation Bar
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withOpacity(0.35),
                              Colors.black.withOpacity(0.80),
                              Colors.black.withOpacity(0.96),
                            ],
                            stops: const [0.0, 0.25, 0.65, 1.0],
                          ),
                        ),
                        child: SafeArea(
                          top: false,
                          bottom: true,
                          minimum: const EdgeInsets.only(bottom: 6),
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              canvasColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                            ),
                            child: BottomNavigationBar(
                              backgroundColor: Colors.transparent,
                              elevation: 0,
                              type: BottomNavigationBarType.fixed,
                              currentIndex: _currentIndex,
                              selectedItemColor: Colors.white,
                              unselectedItemColor: const Color(0xFFB3B3B3),
                              selectedFontSize: 11,
                              unselectedFontSize: 11,
                              iconSize: 22,
                              onTap: (index) {
                                String name = _bottomNavItems[index]['bottommenuName'].toString().toLowerCase().trim();
                                if (name == 'create') {
                                  _showCreateBottomSheet(context);
                                  return;
                                }

                                if (_currentIndex == index) {
                                  _getNavigatorKey(name).currentState?.popUntil((route) => route.isFirst);
                                } else {
                                  setState(() {
                                    _tabHistory.remove(index);
                                    _tabHistory.add(index);
                                    _currentIndex = index;
                                  });
                                }
                              },
                              items: _bottomNavItems.map((item) {
                                String name = item['bottommenuName'].toString();
                                final bool isCreate = name.toLowerCase().trim() == 'create';
                                return BottomNavigationBarItem(
                                  icon: Padding(
                                    padding: const EdgeInsets.only(bottom: 2),
                                    child: SizedBox(
                                      key: isCreate ? _createButtonAnchorKey : null,
                                      width: 22,
                                      height: 22,
                                      child: Icon(_getIconForTab(name), size: 22),
                                    ),
                                  ),
                                  label: name,
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
