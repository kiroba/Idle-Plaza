import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'idle_plaza_home.dart';

/// Standalone Idle Plaza app. The screens live in [IdlePlazaHome] so the
/// Omni-Hub can host the same widget as its Idle Plaza container.
void main() {
  // Windows/Linux have no sqflite platform plugin, so the store would fall
  // back to memory-only there. Point the shared database factory at the
  // FFI implementation on desktop; Android keeps the platform sqflite.
  if (defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  runApp(const IdlePlazaApp());
}

class IdlePlazaApp extends StatelessWidget {
  const IdlePlazaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Idle Plaza',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        primaryColor: const Color(0xFF6200EE),
        scaffoldBackgroundColor: const Color(0xFF0F0F1A),
        cardColor: const Color(0xFF1A1A2E),
      ),
      home: const IdlePlazaHome(),
    );
  }
}
