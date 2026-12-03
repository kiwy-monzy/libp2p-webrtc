import 'package:flutter/material.dart';

import 'services.dart';
import 'ui/home_screen.dart';

/// Root widget with a dark Material 3 theme (teal accent).
class MoqCallApp extends StatelessWidget {
  const MoqCallApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MoQ Call',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      home: HomeScreen(services: services),
    );
  }
}
