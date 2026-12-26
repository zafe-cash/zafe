library;

import 'docs_links.dart';
import 'endpoints.dart';
import 'network_config.dart';

class RelayPreset {
  const RelayPreset({required this.operator, required this.url});

  final String operator;
  final String url;
}

const kRunYourOwnRelayUrl = kDocsRunAServerUrl;

const List<RelayPreset> kMainnetRelayPresets = [
  RelayPreset(operator: 'Zafe', url: kMainnetRelayUrl),
];

const List<RelayPreset> kTestnetRelayPresets = [
  RelayPreset(operator: 'Zafe', url: 'https://testnet.server.zafe.cash'),
];

const List<RelayPreset> kRegtestRelayPresets = [
  RelayPreset(operator: 'This computer', url: kRegtestRelayUrl),
];

const List<RelayPreset> _networkRelayPresets = kZafeNetwork == 'main'
    ? kMainnetRelayPresets
    : kZafeNetwork == 'test'
    ? kTestnetRelayPresets
    : kRegtestRelayPresets;

List<RelayPreset> get kRelayPresets => [
  if (!kZafeRelayIsPlaceholder &&
      !_networkRelayPresets.any((p) => p.url == kZafeRelayUrl))
    const RelayPreset(operator: 'Zafe', url: kZafeRelayUrl),
  ..._networkRelayPresets,
];

RelayPreset? relayPresetFor(String url, [List<RelayPreset>? presets]) {
  for (final preset in presets ?? kRelayPresets) {
    if (preset.url == url) return preset;
  }
  return null;
}

class RelayInput {
  const RelayInput.ok(String this.url, {this.token}) : error = null;
  const RelayInput.invalid(String this.error) : url = null, token = null;

  final String? url;
  final String? token;
  final String? error;
}

RelayInput parseRelayInput(String input, {String network = kZafeNetwork}) {
  var text = input.trim();
  String? token;
  final hash = text.indexOf('#');
  if (hash >= 0) {
    token = text.substring(hash + 1).trim();
    text = text.substring(0, hash).trim();
    if (token.isEmpty) token = null;
  }
  if (text.isNotEmpty && !text.contains('://')) text = 'https://$text';
  final check = checkEndpointUrl(text, network: network);
  if (check.url == null) return RelayInput.invalid(check.error!);
  return RelayInput.ok(check.url!, token: token);
}
