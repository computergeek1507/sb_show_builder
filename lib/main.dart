import 'package:flutter/material.dart';

import 'app_state.dart';
import 'card/card_page.dart';
import 'card/card_state.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = ShowState(autosave: true);
  await state.restore();
  runApp(SbShowBuilderApp(state: state));
}

class SbShowBuilderApp extends StatelessWidget {
  const SbShowBuilderApp({super.key, required this.state});
  final ShowState state;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SB Show Builder',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: Colors.amber,
      useMaterial3: true,
    ),
    home: AppShell(state: state),
  );
}

/// The two halves of the app, side by side on a rail: the show designer
/// (layout, effects, render) and "Card from xLights" (the former SB Card
/// Builder: convert an xLights show folder for an SB Player or SB Pixel 16).
/// Both stay alive when hidden, so switching keeps their work.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.state});
  final ShowState state;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final card = CardState(remember: true);
  var mode = 0;

  @override
  void initState() {
    super.initState();
    card.restore(); // last show/card folders and choices
  }

  @override
  void dispose() {
    card.dispose();
    super.dispose();
  }

  Widget _page(int i, Widget child) => Visibility(
    visible: mode == i,
    maintainState: true, // hidden page's tickers stop (TickerMode off)
    child: child,
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Row(
      children: [
        NavigationRail(
          selectedIndex: mode,
          labelType: NavigationRailLabelType.all,
          minWidth: 64,
          onDestinationSelected: (i) => setState(() => mode = i),
          destinations: const [
            NavigationRailDestination(
              icon: Icon(Icons.auto_awesome_outlined),
              selectedIcon: Icon(Icons.auto_awesome),
              label: Text('Show'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.sd_card_outlined),
              selectedIcon: Icon(Icons.sd_card),
              label: Text('xLights'),
            ),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Stack(
            children: [
              _page(0, HomePage(state: widget.state)),
              _page(1, CardBuilderPage(state: card)),
            ],
          ),
        ),
      ],
    ),
  );
}
