import 'package:material_ui/material_ui.dart';

import '../../services/calendar_service.dart';

class OAuthCredentialsResult {
  final String clientId;
  final String clientSecret;

  const OAuthCredentialsResult({
    required this.clientId,
    required this.clientSecret,
  });
}

class OAuthCredentialsDialog extends StatefulWidget {
  const OAuthCredentialsDialog({super.key});

  @override
  State<OAuthCredentialsDialog> createState() => _OAuthCredentialsDialogState();
}

class _OAuthCredentialsDialogState extends State<OAuthCredentialsDialog> {
  final _clientIdController = TextEditingController();
  final _clientSecretController = TextEditingController();
  final _jsonPasteController = TextEditingController();

  bool _obscureSecret = true;
  bool _showJsonPaste = false;
  String? _error;

  @override
  void dispose() {
    _clientIdController.dispose();
    _clientSecretController.dispose();
    _jsonPasteController.dispose();
    super.dispose();
  }

  void _importFromJson() {
    try {
      final (clientId, clientSecret) =
          GoogleCalendarService.parseCredentialsJson(_jsonPasteController.text);
      setState(() {
        _clientIdController.text = clientId;
        _clientSecretController.text = clientSecret;
        _showJsonPaste = false;
        _error = null;
      });
    } on CalendarSyncException catch (e) {
      setState(() => _error = e.message);
    }
  }

  void _submit() {
    final id = _clientIdController.text.trim();
    final secret = _clientSecretController.text.trim();
    if (id.isEmpty || secret.isEmpty) {
      setState(() => _error = 'Both Client ID and Client Secret are required.');
      return;
    }
    Navigator.of(context).pop(
      OAuthCredentialsResult(clientId: id, clientSecret: secret),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Google OAuth2 Credentials'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter your Google Cloud Console Desktop App OAuth2 Client ID and Client Secret. '
                'Secrets are stored locally with restricted permissions.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _clientIdController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'OAuth Client ID',
                  hintText: '123456789-abc....apps.googleusercontent.com',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _clientSecretController,
                obscureText: _obscureSecret,
                decoration: InputDecoration(
                  labelText: 'OAuth Client Secret',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: _obscureSecret ? 'Show secret' : 'Hide secret',
                    onPressed: () =>
                        setState(() => _obscureSecret = !_obscureSecret),
                    icon: Icon(
                      _obscureSecret
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () =>
                    setState(() => _showJsonPaste = !_showJsonPaste),
                icon: Icon(
                  _showJsonPaste ? Icons.expand_less : Icons.content_paste,
                  size: 18,
                ),
                label: Text(
                  _showJsonPaste
                      ? 'Hide JSON paste'
                      : 'Or paste credentials.json',
                ),
              ),
              if (_showJsonPaste) ...[
                const SizedBox(height: 6),
                TextField(
                  controller: _jsonPasteController,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Paste credentials.json content',
                    hintText: '{"installed":{"client_id":...}}',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: _importFromJson,
                    child: const Text('Extract Client ID & Secret'),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Save Credentials'),
        ),
      ],
    );
  }
}

