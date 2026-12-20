import 'package:material_ui/material_ui.dart';

import '../coach/providers.dart';
import '../data/key_store.dart';
import '../engine/analyzers/registry.dart';
import 'services.dart';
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

  /// On-phone model: installed?, download percent while downloading.
  bool? modelInstalled;
  int? downloadPercent;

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
    setState(() { downloadPercent = 0; keyStatus = null; });
    try {
      await for (final p in m.install()) {
        if (mounted) setState(() => downloadPercent = p);
      }
      if (mounted) setState(() { modelInstalled = true; keyStatus = '${m.name} is ready. Tap Save to use it.'; });
    } catch (_) {
      if (mounted) setState(() => keyStatus = 'Download failed. Check the connection and free space, then try again.');
    } finally {
      if (mounted) setState(() => downloadPercent = null);
    }
  }

  Future<void> _deleteModel() async {
    final m = s.coach.local;
    if (m == null) return;
    await m.delete();
    if (mounted) setState(() { modelInstalled = false; keyStatus = '${m.name} removed from this phone.'; });
  }

  List<Widget> _modelPanel() {
    final m = s.coach.local;
    if (m == null) return [const Text('This build has no on-phone model.', style: TextStyle(color: PC.muted))];
    final gb = (m.downloadBytes / 1e9).toStringAsFixed(1);
    return [
      Text('${m.name} runs fully on this phone, also in airplane mode. One-time download of $gb GB '
          '(use Wi-Fi); needs Android 11+ and about 8 GB of RAM.',
          style: const TextStyle(color: PC.muted)),
      const SizedBox(height: 10),
      if (downloadPercent != null) ...[
        LinearProgressIndicator(value: downloadPercent! / 100),
        const SizedBox(height: 6),
        Text('Downloading… $downloadPercent%', style: const TextStyle(color: PC.muted)),
      ] else if (modelInstalled == true)
        OutlinedButton(key: const Key('model-delete'), onPressed: _deleteModel, child: Text('Delete ${m.name} ($gb GB)'))
      else
        FilledButton(key: const Key('model-download'), onPressed: _downloadModel, child: Text('Download ${m.name} ($gb GB)')),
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
      model: model.text.trim().isEmpty ? provider.defaultModel : model.text.trim(),
      key: provider.needsKey ? k : '',
      address: provider.needsAddress ? address : null,
    );
    keyField.clear();
    final back = await s.keys.read();
    setState(() { saved = back; keyStatus = provider.needsKey ? 'Key saved.' : 'Saved.'; });
  }

  Future<void> _testKey() async {
    final k = saved;
    if (k == null) return;
    setState(() => keyStatus = 'Testing…');
    final r = await s.coach.testKey(Provider.byName(k.provider), k.model, k.key, address: k.address);
    if (mounted) setState(() => keyStatus = r.error ?? 'The key works.');
  }

  Future<void> _deleteAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete all my data?'),
        content: const Text('This removes your history, settings and AI key from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete everything')),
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
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Label('Sport'),
        DropdownButtonFormField<String>(
          initialValue: p.sport,
          items: [for (final x in activeSports) DropdownMenuItem(value: x.key, child: Text('${x.icon}  ${x.name}'))],
          onChanged: (v) => setState(() => s.updateProfile(p.copyWith(sport: v))),
        ),
        const SizedBox(height: 20),
        const Label('Level'),
        Choice(
          options: const {'beginner': 'Beginner', 'intermediate': 'Intermediate', 'advanced': 'Advanced'},
          value: p.level,
          onChanged: (v) => setState(() => s.updateProfile(p.copyWith(level: v))),
        ),
        const SizedBox(height: 20),
        const Label('Dominant hand'),
        Choice(
          options: const {'right': 'Right', 'left': 'Left'},
          value: p.hand,
          onChanged: (v) => setState(() => s.updateProfile(p.copyWith(hand: v))),
        ),
        const SizedBox(height: 20),
        const Label('Camera'),
        Choice(
          options: const {'back': 'Back', 'front': 'Front'},
          value: s.settings.camera,
          onChanged: (v) => setState(() => s.settings.setCamera(v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Spoken cues'),
          value: s.settings.voice,
          onChanged: (v) => setState(() => s.settings.setVoice(v)),
        ),
        const Divider(height: 40),
        const Label('AI coach (optional)'),
        const Text('Use the on-phone model, your own free-tier key, or Ollama on your own computer. '
            'Only session numbers are used, never video.',
            style: TextStyle(color: PC.muted)),
        const SizedBox(height: 12),
        DropdownButtonFormField<Provider>(
          key: const Key('ai-provider'),
          initialValue: provider,
          items: [for (final x in Provider.values) DropdownMenuItem(value: x, child: Text(x.label))],
          onChanged: (v) => setState(() {
            provider = v ?? Provider.gemini;
            model.text = provider.defaultModel;
          }),
        ),
        const SizedBox(height: 10),
        if (provider != Provider.onDevice) ...[
          TextField(controller: model, decoration: const InputDecoration(labelText: 'Model')),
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
            decoration: InputDecoration(labelText: 'API key', helperText: 'Get one at ${provider.keyPage}'),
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
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: _saveKey, child: Text(provider.needsKey ? 'Save key' : 'Save'))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton(onPressed: saved == null ? null : _testKey, child: const Text('Test'))),
        ]),
        if (saved != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${Provider.byName(saved!.provider).label} · ${saved!.model}'),
            subtitle: Text(saved!.provider == Provider.onDevice.name
                ? 'Runs on this phone'
                : saved!.address != null ? 'At ${saved!.address}' : 'Key ${saved!.masked}'),
            trailing: TextButton(
              onPressed: () async {
                await s.keys.clear();
                setState(() { saved = null; keyStatus = 'Key removed.'; });
              },
              child: const Text('Remove'),
            ),
          ),
        if (keyStatus != null) Text(keyStatus!, style: const TextStyle(color: PC.muted)),
        const Divider(height: 40),
        TextButton(
          onPressed: _deleteAll,
          style: TextButton.styleFrom(foregroundColor: PC.bad),
          child: const Text('Delete all my data'),
        ),
      ]),
    );
  }
}
