import 'package:material_ui/material_ui.dart';

import '../coach/providers.dart';
import '../data/key_store.dart';
import '../data/profile.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';

import 'package:package_info_plus/package_info_plus.dart';

import 'demo_screen.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  final AppServices services;
  const SettingsScreen({super.key, required this.services});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SavedKey? saved;
  Provider provider = Provider.gemini;
  final model = TextEditingController(text: Provider.gemini.defaultModel);
  final keyField = TextEditingController();
  final addressField = TextEditingController();
  String? keyStatus;

  /// Is the on-phone model installed?
  bool? modelInstalled;

  AppServices get s => widget.services;

  @override
  void initState() {
    super.initState();
    s.keys.read().then((k) {
      if (!mounted || k == null) return;
      setState(() {
        saved = k;
        provider = Provider.byName(k.provider);
        model.text = k.model;
        addressField.text = k.address ?? '';
      });
    });
    _checkModel();
    if (s.modelDownload.value != null) _downloadModel(); // started on an earlier visit: follow it
  }

  Future<void> _checkModel() async {
    final m = s.coach.local;
    if (m == null) return;
    final ok = await m.isInstalled().catchError((_) => false);
    if (mounted) setState(() => modelInstalled = ok);
  }

  Future<void> _downloadModel() async {
    final m = s.coach.local;
    if (m == null) return;
    if (keyStatus != null) setState(() => keyStatus = null);
    try {
      await s.downloadModel();
      if (mounted) {
        setState(() {
          modelInstalled = true;
          keyStatus = '${m.name} is ready. Tap Save to use it.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => keyStatus = 'Download failed. Check the connection and free space, then try again.',
        );
      }
    }
  }

  Future<void> _deleteModel() async {
    final m = s.coach.local;
    if (m == null) return;
    await m.delete();
    if (mounted) {
      setState(() {
        modelInstalled = false;
        keyStatus = '${m.name} removed from this phone.';
      });
    }
  }

  List<Widget> _modelPanel() {
    final m = s.coach.local;
    if (m == null) {
      return [
        const Text(
          'This build has no on-phone model.',
          style: TextStyle(color: PC.haze),
        ),
      ];
    }
    final gb = (m.downloadBytes / 1e9).toStringAsFixed(1);
    return [
      Text(
        '${m.name} runs fully on this phone, also in airplane mode. One-time download of $gb GB '
        '(use Wi-Fi); needs Android 11+ and about 8 GB of RAM.',
        style: const TextStyle(color: PC.haze),
      ),
      const SizedBox(height: 10),
      ValueListenableBuilder(
        valueListenable: s.modelDownload,
        builder: (context, percent, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (percent != null) ...[
              LinearProgressIndicator(value: percent / 100),
              const SizedBox(height: 6),
              Text(
                'Downloading… $percent%',
                style: const TextStyle(color: PC.haze),
              ),
            ] else if (modelInstalled == true)
              OutlinedButton(
                key: const Key('model-delete'),
                onPressed: _deleteModel,
                child: Text('Delete ${m.name} ($gb GB)'),
              )
            else
              FilledButton(
                key: const Key('model-download'),
                onPressed: _downloadModel,
                child: Text('Download ${m.name} ($gb GB)'),
              ),
          ],
        ),
      ),
    ];
  }

  @override
  void dispose() {
    model.dispose();
    keyField.dispose();
    addressField.dispose();
    super.dispose();
  }

  Future<void> _saveKey() async {
    final k = keyField.text.trim();
    final address = addressField.text.trim();
    if (provider.needsKey && k.isEmpty) return;
    if (provider.needsAddress && address.isEmpty) return;
    await s.keys.write(
      provider: provider.name,
      model: model.text.trim().isEmpty
          ? provider.defaultModel
          : model.text.trim(),
      key: provider.needsKey ? k : '',
      address: provider.needsAddress ? address : null,
    );
    if (!mounted) return;
    keyField.clear();
    final back = await s.keys.read();
    if (!mounted) return;
    setState(() {
      saved = back;
      keyStatus = provider.needsKey ? 'Key saved.' : 'Saved.';
    });
  }

  Future<void> _testKey() async {
    final k = saved;
    if (k == null) return;
    setState(() => keyStatus = 'Testing…');
    final r = await s.coach.testKey(
      Provider.byName(k.provider),
      k.model,
      k.key,
      address: k.address,
    );
    if (mounted) setState(() => keyStatus = r.error ?? 'The key works.');
  }

  /// Saves first, then rebuilds (a setState callback must not return a Future).
  Future<void> _update(Profile next) async {
    await s.updateProfile(next);
    if (mounted) setState(() {});
  }

  Future<void> _deleteAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete all my data?'),
        content: const Text(
          'This removes your history, settings and AI key from this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            style: FilledButton.styleFrom(
              backgroundColor: PC.bad,
              foregroundColor: PC.ink,
            ),
            child: const Text('Delete everything'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final nav = Navigator.of(context);
    await s.deleteEverything();
    nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final p = s.profile.value;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Readable(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const Label('Sport'),
            DropdownButtonFormField<String>(
              isExpanded: true,
              // Floating rounded menu over the screen, not a full-width list.
              borderRadius: BorderRadius.circular(20),
              dropdownColor: PC.night,
              elevation: 12,
              menuMaxHeight: 420,
              icon: const Icon(Icons.expand_more_rounded),
              initialValue: p.sport,
              items: [
                for (final x in activeSports)
                  DropdownMenuItem(value: x.key, child: Text(x.name)),
              ],
              onChanged: (v) => _update(p.copyWith(sport: v)),
            ),
            const SizedBox(height: 20),
            const Label('Level'),
            Choice(
              label: 'Level',
              options: const {
                'beginner': 'Beginner',
                'intermediate': 'Intermediate',
                'advanced': 'Advanced',
              },
              value: p.level,
              onChanged: (v) => _update(p.copyWith(level: v)),
            ),
            const SizedBox(height: 20),
            const Label('Dominant hand'),
            Choice(
              label: 'Dominant hand',
              options: const {'right': 'Right', 'left': 'Left'},
              value: p.hand,
              onChanged: (v) => _update(p.copyWith(hand: v)),
            ),
            const SizedBox(height: 20),
            const Label('Camera'),
            Choice(
              label: 'Camera',
              options: const {'back': 'Back', 'front': 'Front'},
              value: s.settings.camera,
              onChanged: (v) async {
                await s.settings.setCamera(v);
                if (mounted) setState(() {});
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Spoken cues'),
              value: s.settings.voice,
              onChanged: (v) async {
                await s.settings.setVoice(v);
                if (mounted) setState(() {});
              },
            ),
            const Divider(height: 40),
            const Label('AI coach (optional)'),
            const Text(
              'Use the on-phone model, your own free-tier key, or Ollama on your own computer. '
              'Only session numbers are used, never video.',
              style: TextStyle(color: PC.haze),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<Provider>(
              key: const Key('ai-provider'),
              isExpanded: true,
              // Floating rounded menu over the screen, not a full-width list.
              borderRadius: BorderRadius.circular(20),
              dropdownColor: PC.night,
              elevation: 12,
              menuMaxHeight: 420,
              icon: const Icon(Icons.expand_more_rounded),
              initialValue: provider,
              items: [
                for (final x in Provider.values)
                  DropdownMenuItem(
                    value: x,
                    child: Text(x.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                provider = v ?? Provider.gemini;
                model.text = provider.defaultModel;
              }),
            ),
            const SizedBox(height: 10),
            if (provider != Provider.onDevice) ...[
              TextField(
                controller: model,
                decoration: const InputDecoration(labelText: 'Model'),
              ),
              const SizedBox(height: 10),
            ],
            if (provider == Provider.onDevice)
              ..._modelPanel()
            else if (provider.needsKey)
              TextField(
                key: const Key('ai-key-field'),
                controller: keyField,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'API key',
                  helperText: 'Get one at ${provider.keyPage}',
                ),
              )
            else
              TextField(
                key: const Key('ai-address-field'),
                controller: addressField,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: "Computer's address",
                  hintText: '192.168.1.20',
                  helperText: 'Run tools/local-ai setup on your Mac or Windows PC; it prints this address.',
                ),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saveKey,
                    child: Text(provider.needsKey ? 'Save key' : 'Save'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: saved == null ? null : _testKey,
                    child: const Text('Test'),
                  ),
                ),
              ],
            ),
            if (saved != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${Provider.byName(saved!.provider).label} · ${saved!.model}',
                ),
                subtitle: Text(
                  saved!.provider == Provider.onDevice.name
                      ? 'Runs on this phone'
                      : saved!.address != null
                      ? 'At ${saved!.address}'
                      : 'Key ${saved!.masked}',
                ),
                trailing: TextButton(
                  onPressed: () async {
                    await s.keys.clear();
                    if (!mounted) return;
                    setState(() {
                      saved = null;
                      keyStatus = 'Key removed.';
                    });
                  },
                  child: const Text('Remove'),
                ),
              ),
            if (keyStatus != null)
              Text(keyStatus!, style: const TextStyle(color: PC.haze)),
            const Divider(height: 40),
            TextButton(
              onPressed: _deleteAll,
              style: TextButton.styleFrom(foregroundColor: PC.bad),
              child: const Text('Delete all my data'),
            ),
            const Divider(height: 40),
            _DemoRow(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => DemoScreen(services: s)),
              ),
            ),
            const SizedBox(height: 28),
            const _About(),
          ],
        ),
      ),
    );
  }
}

/// Opens the boxing guard demo: a real clip with timed instructions.
class _DemoRow extends StatelessWidget {
  final VoidCallback onTap;
  const _DemoRow({required this.onTap});
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Watch a demo. A real boxing session played through the coach.',
    excludeSemantics: true,
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('open-demo'),
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: PC.hairline),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            // At least 132 tall; grows with large text instead of clipping it.
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 132),
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: 110,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const Photo(
                          'assets/demo/boxing_guard_poster.jpg',
                          alignment: Alignment(0, -0.2),
                        ),
                        const ColoredBox(color: PC.scrimSoft),
                        const Center(
                          child: CircleAvatar(
                            radius: 22,
                            backgroundColor: PC.frost,
                            child: Icon(
                              Icons.play_arrow_rounded,
                              color: PC.ink,
                              size: 28,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(126, 18, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Watch a demo',
                          style: TextStyle(
                            fontSize: TS.title,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'A real boxing session played through the coach: live cues, score and summary.',
                          style: TextStyle(
                            color: PC.haze,
                            fontSize: TS.caption,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// App icon, name and version at the very bottom of Settings.
class _About extends StatelessWidget {
  const _About();
  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: PackageInfo.fromPlatform().catchError(
      (Object _) => PackageInfo(
        appName: '',
        packageName: '',
        version: '',
        buildNumber: '',
      ),
    ),
    builder: (context, snap) {
      final v = snap.data?.version ?? '';
      return Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Image.asset(
              'assets/brand/icon.png',
              width: 64,
              height: 64,
              cacheWidth: (64 * MediaQuery.devicePixelRatioOf(context)).round(),
              semanticLabel: 'PocketCoach app icon',
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'PocketCoach AI',
            style: TextStyle(
              fontSize: TS.bodyLarge,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            v.isEmpty
                ? 'Runs on this phone'
                : 'Version $v · runs on this phone',
            style: const TextStyle(color: PC.mist, fontSize: TS.label),
          ),
        ],
      );
    },
  );
}
