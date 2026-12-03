import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../engine/call_session.dart';
import '../models.dart';
import '../services.dart';
import 'call_screen.dart';

/// Home screen: join a room, see which devices are online, place calls.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _nameController = TextEditingController();
  final _roomController = TextEditingController();
  final _relayController = TextEditingController();
  bool _callRouteActive = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.services.settings.name;
    _roomController.text = widget.services.settings.room;
    _relayController.text = widget.services.settings.relayUrl;
    widget.services.session.addListener(_sessionChanged);
    widget.services.addListener(_servicesChanged);
  }

  void _sessionChanged() {
    final session = widget.services.session;
    if (session.status == CallStatus.active && !_callRouteActive && mounted) {
      _callRouteActive = true;
      Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => CallScreen(services: widget.services),
            ),
          )
          .then((_) {
        _callRouteActive = false;
        // Leaving the call screen while still active hangs up.
        if (widget.services.session.status == CallStatus.active) {
          widget.services.session.hangUp();
        }
      });
    }
    if (mounted) setState(() {});
  }

  void _servicesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.services.session.removeListener(_sessionChanged);
    widget.services.removeListener(_servicesChanged);
    _nameController.dispose();
    _roomController.dispose();
    _relayController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    final session = services.session;
    return Scaffold(
      appBar: AppBar(title: const Text('MoQ Call')),
      body: Stack(
        children: [
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _SettingsCard(services: services, controllers: (_nameController, _roomController, _relayController)),
                const SizedBox(height: 16),
                _ConnectionCard(services: services),
                if (services.joined) ...[
                  const SizedBox(height: 16),
                  _PeersCard(services: services),
                ],
                const SizedBox(height: 16),
                _LogsCard(services: services),
              ],
            ),
          ),
          // Incoming call overlay.
          if (session.status == CallStatus.incoming)
            _IncomingCallOverlay(services: services),
          // Dialing overlay.
          if (session.status == CallStatus.dialing)
            _DialingOverlay(services: services),
        ],
      ),
    );
  }
}

typedef _Controllers = (TextEditingController, TextEditingController, TextEditingController);

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.services, required this.controllers});

  final AppServices services;
  final _Controllers controllers;

  @override
  Widget build(BuildContext context) {
    final (name, room, relay) = controllers;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Your identity', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(
                labelText: 'Display name',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => services.settings.name = v,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: room,
              decoration: const InputDecoration(
                labelText: 'Room code (both devices join the same room)',
                prefixIcon: Icon(Icons.meeting_room_outlined),
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => services.settings.room = v,
            ),
            const SizedBox(height: 12),
            if (Platform.isWindows)
              SwitchListTile(
                title: const Text('Host relay on this device'),
                subtitle: const Text('Listens on 0.0.0.0:4443 for LAN calls'),
                value: services.settings.hostRelay,
                onChanged: (v) {
                  services.settings.hostRelay = v;
                  services.save();
                },
              ),
            if (!Platform.isWindows)
              TextField(
                controller: relay,
                decoration: const InputDecoration(
                  labelText: 'Relay URL',
                  hintText: 'https://192.168.1.20:4443',
                  prefixIcon: Icon(Icons.lan_outlined),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => services.settings.relayUrl = v,
              ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (services.connectError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  services.connectError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Row(
              children: [
                Icon(
                  services.joined ? Icons.check_circle : Icons.wifi_off,
                  color: services.joined ? Colors.tealAccent : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    services.joined
                        ? 'Connected - room "${services.settings.room}"'
                        : services.connecting
                            ? 'Connecting...'
                            : 'Not connected',
                  ),
                ),
                FilledButton(
                  onPressed: services.connecting
                      ? null
                      : (services.joined ? services.leave : services.connectAndJoin),
                  child: Text(services.joined ? 'Leave' : 'Join'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PeersCard extends StatelessWidget {
  const _PeersCard({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final peers = services.engine.peers.keys.toList()..sort();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Devices in room', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (peers.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('Waiting for other devices to join...'),
              )
            else
              ...peers.map((path) {
                final name = path.split('/').last;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.devices_other),
                  title: Text(name),
                  subtitle: Text(path, style: const TextStyle(fontSize: 11)),
                  trailing: FilledButton.icon(
                    icon: const Icon(Icons.call),
                    label: const Text('Call'),
                    onPressed: () => services.session.invite(path, name),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _LogsCard extends StatelessWidget {
  const _LogsCard({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Log', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                reverse: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in services.logs)
                      Text(
                        line,
                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IncomingCallOverlay extends StatelessWidget {
  const _IncomingCallOverlay({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final session = services.session;
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.75),
        child: Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.call_received, size: 48),
                  const SizedBox(height: 12),
                  Text('Incoming call', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(session.peerName ?? ''),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.call_end),
                        label: const Text('Reject'),
                        onPressed: session.reject,
                      ),
                      const SizedBox(width: 16),
                      FilledButton.icon(
                        icon: const Icon(Icons.call),
                        label: const Text('Accept'),
                        onPressed: session.accept,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DialingOverlay extends StatelessWidget {
  const _DialingOverlay({required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final session = services.session;
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.6),
        child: Center(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('Calling ${session.peerName ?? ''}...'),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.call_end),
                    label: const Text('Cancel'),
                    onPressed: session.hangUp,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
