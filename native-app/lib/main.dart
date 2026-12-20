import 'package:material_ui/material_ui.dart';

import 'home.dart';
import 'theme.dart';

void main() {
  runApp(const OmniSuiteApp());
}

class OmniSuiteApp extends StatelessWidget {
  const OmniSuiteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Omni Suite',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomePage(),
    );
  }
}
