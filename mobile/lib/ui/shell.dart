import 'package:material_ui/material_ui.dart';

import 'history_screen.dart';
import 'home_screen.dart';
import 'services.dart';
import 'settings_screen.dart';
import 'theme.dart';

/// The three top-level destinations, on a Material navigation bar drawn as a floating pill.
class Shell extends StatefulWidget {
  final AppServices services;
  const Shell({super.key, required this.services});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;

  void _go(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    // Tabs are rebuilt on each visit so Home and History always show the latest sessions.
    final body = switch (tab) {
      1 => HistoryScreen(key: const ValueKey('history'), services: s),
      2 => SettingsScreen(key: const ValueKey('settings'), services: s),
      _ => HomeScreen(key: const ValueKey('home'), services: s, onShowHistory: () => _go(1)),
    };
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _go(0); // system Back on another tab returns to Train first
      },
      child: LayoutBuilder(builder: (context, c) {
        // Expanded width (tablet, phone in landscape): a navigation rail beside the content.
        if (c.maxWidth >= 600) {
          return Scaffold(
            body: SafeArea(
              right: false,
              child: Row(children: [
                NavigationRail(
                  selectedIndex: tab,
                  onDestinationSelected: _go,
                  backgroundColor: Colors.transparent,
                  indicatorColor: PC.ice,
                  labelType: NavigationRailLabelType.all,
                  selectedIconTheme: const IconThemeData(color: PC.ink),
                  unselectedIconTheme: const IconThemeData(color: PC.haze),
                  selectedLabelTextStyle: const TextStyle(fontFamily: 'Poppins', fontSize: TS.label, fontWeight: FontWeight.w600, color: PC.frost),
                  unselectedLabelTextStyle: const TextStyle(fontFamily: 'Poppins', fontSize: TS.label, color: PC.mist),
                  destinations: const [
                    NavigationRailDestination(icon: Icon(Icons.sports_mma_rounded), label: Text('Train')),
                    NavigationRailDestination(icon: Icon(Icons.history_rounded), label: Text('History')),
                    NavigationRailDestination(icon: Icon(Icons.tune_rounded), label: Text('Settings')),
                  ],
                ),
                const VerticalDivider(width: 1),
                // The rail's SafeArea leaves the right edge open; the content keeps clear of a cutout there.
                Expanded(child: SafeArea(left: false, child: body)),
              ]),
            ),
          );
        }
        return Scaffold(
          body: body,
          bottomNavigationBar: _bar(),
        );
      }),
    );
  }

  Widget _bar() => SafeArea(
        minimum: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: DecoratedBox(
            decoration: const ShapeDecoration(
              shape: StadiumBorder(side: BorderSide(color: PC.hairline)),
              shadows: [BoxShadow(color: PC.shadow, blurRadius: 24, offset: Offset(0, 8))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: NavigationBarTheme(
                data: NavigationBarThemeData(
                  height: 68,
                  backgroundColor: PC.night,
                  indicatorColor: PC.ice,
                  labelTextStyle: WidgetStateProperty.resolveWith((st) => TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: TS.label,
                        fontWeight: st.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
                        color: st.contains(WidgetState.selected) ? PC.frost : PC.mist,
                      )),
                  iconTheme: WidgetStateProperty.resolveWith(
                      (st) => IconThemeData(color: st.contains(WidgetState.selected) ? PC.ink : PC.haze)),
                ),
                child: NavigationBar(
                  selectedIndex: tab,
                  onDestinationSelected: _go,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: const [
                    NavigationDestination(icon: Icon(Icons.sports_mma_rounded), label: 'Train', tooltip: 'Train'),
                    NavigationDestination(icon: Icon(Icons.history_rounded), label: 'History', tooltip: 'History'),
                    NavigationDestination(icon: Icon(Icons.tune_rounded), label: 'Settings', tooltip: 'Settings'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
