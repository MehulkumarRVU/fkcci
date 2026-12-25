/// AI providers: free cloud tiers (checked 2026-12-20; free model lists change often, so the
/// model is editable in Settings) and Ollama on the user's own Mac or Windows PC on the same
/// Wi-Fi (no key, nothing leaves the home network), or Gemma 4 E2B on the phone itself (nothing
/// leaves the phone). All network providers but Gemini use the OpenAI chat API.
enum Provider {
  gemini('Google Gemini', 'https://generativelanguage.googleapis.com/v1beta', 'gemini-flash-latest',
      'aistudio.google.com/apikey'),
  openrouter('OpenRouter', 'https://openrouter.ai/api/v1', 'openrouter/free', 'openrouter.ai/keys'),
  groq('Groq', 'https://api.groq.com/openai/v1', 'openai/gpt-oss-20b', 'console.groq.com/keys'),
  nvidia('NVIDIA NIM', 'https://integrate.api.nvidia.com/v1', 'openai/gpt-oss-20b', 'build.nvidia.com'),
  ollama('Ollama (your computer)', '', 'gemma4:e2b-it-qat', 'tools/local-ai/README.md in the repo'),
  onDevice('On this phone (Gemma 4 E2B)', '', 'gemma-4-E2B-it', 'Settings: download once, then works offline');

  final String label, baseUrl, defaultModel, keyPage;
  const Provider(this.label, this.baseUrl, this.defaultModel, this.keyPage);

  /// Cloud providers need the user's key; Ollama needs the computer's address instead;
  /// the on-phone model needs neither.
  bool get needsKey => this != Provider.ollama && this != Provider.onDevice;
  bool get needsAddress => this == Provider.ollama;

  static Provider byName(String name) => Provider.values.firstWhere((p) => p.name == name, orElse: () => Provider.gemini);
}
