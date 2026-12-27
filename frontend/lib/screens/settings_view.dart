import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../native_dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart' show openExternalUrl;

const List<(String, String)> _kLocales = [
  ('en', 'English'),
  ('zh-Hans', '简体中文'),
  ('zh-Hant', '繁體中文'),
  ('ja-JP', '日本語'),
  ('ko-KR', '한국어'),
  ('es-ES', 'Español (España)'),
  ('es-419', 'Español (Latinoamérica)'),
  ('fr-FR', 'Français'),
  ('de-DE', 'Deutsch'),
  ('it-IT', 'Italiano'),
  ('pt-BR', 'Português (Brasil)'),
  ('ru', 'Русский'),
  ('hi-IN', 'हिन्दी'),
  ('ar', 'العربية'),
  ('bn', 'বাংলা'),
  ('da', 'Dansk'),
  ('fi', 'Suomi'),
  ('nb', 'Norsk bokmål'),
  ('nl', 'Nederlands'),
  ('pl', 'Polski'),
  ('sv', 'Svenska'),
  ('tr', 'Türkçe'),
  ('uk', 'Українська'),
  ('vi', 'Tiếng Việt'),
  ('th', 'ไทย'),
  ('id-ID', 'Bahasa Indonesia'),
  ('ms', 'Bahasa Melayu'),
  ('cs', 'Čeština'),
  ('el', 'Ελληνικά'),
  ('he', 'עברית'),
  ('hu', 'Magyar'),
  ('ro', 'Română'),
  ('sk', 'Slovenčina'),
  ('sl', 'Slovenščina'),
  ('sr', 'Српски'),
  ('bg', 'Български'),
  ('hr', 'Hrvatski'),
  ('lt', 'Lietuvių'),
  ('lv', 'Latviešu'),
  ('et', 'Eesti'),
  ('sw', 'Kiswahili'),
  ('fil', 'Filipino'),
  ('am', 'አማርኛ'),
  ('ta', 'தமிழ்'),
  ('te', 'తెలుగు'),
  ('kn', 'ಕನ್ನಡ'),
  ('ml', 'മലയാളം'),
  ('mr', 'मराठी'),
  ('gu', 'ગુજરાતી'),
  ('pa', 'ਪੰਜਾਬੀ'),
  ('ur', 'اردو'),
];

class _SettingsSectionDef {
  final String id;
  final String title;
  final IconData icon;
  final List<String> keywords;

  const _SettingsSectionDef(this.id, this.title, this.icon, this.keywords);
}

const List<_SettingsSectionDef> _sections = [
  _SettingsSectionDef('account', 'Account', Icons.person_outline_rounded, ['account', 'profile', 'name', 'email', 'photo', 'organization', 'verification', 'logged in']),
  _SettingsSectionDef('billing', 'Billing', Icons.credit_card_outlined, ['billing', 'plan', 'subscription', 'payment', 'upgrade', 'free', 'pro', 'usage']),
  _SettingsSectionDef('appearance', 'Appearance', Icons.palette_outlined, ['appearance', 'theme', 'dark', 'light', 'font', 'zoom', 'motion', 'contrast', 'popups', 'transcript', 'width', 'language']),
  _SettingsSectionDef('instructions', 'Your Claude', Icons.auto_awesome_outlined, ['your claude', 'instructions', 'memory', 'personalization', 'custom', 'prompt']),
  _SettingsSectionDef('tools', 'Capabilities', Icons.widgets_outlined, ['capabilities', 'tools', 'charts', 'files', 'internet', 'artifacts', 'sandbox', 'voice', 'microphone']),
  _SettingsSectionDef('notifications', 'Notifications', Icons.notifications_none_rounded, ['notifications', 'push', 'email', 'mentions', 'comments', 'artifacts']),
  _SettingsSectionDef('privacy', 'Privacy', Icons.shield_outlined, ['privacy', 'data', 'cookies', 'location', 'training', 'export']),
  _SettingsSectionDef('wellbeing', 'Wellbeing', Icons.favorite_border_rounded, ['wellbeing', 'break', 'quiet', 'hours', 'report', 'time', 'focus']),
  _SettingsSectionDef('plugins', 'Plugins', Icons.extension_outlined, ['plugins', 'connectors', 'skills', 'gmail', 'calendar', 'drive']),
  _SettingsSectionDef('code', 'Code', Icons.code_rounded, ['code', 'cowork', 'workspace', 'editor', 'folder']),
  _SettingsSectionDef('desktop', 'Desktop app', Icons.computer_rounded, ['desktop app', 'tray', 'startup', 'shortcut', 'updates', 'channel', 'telemetry']),
  _SettingsSectionDef('general', 'General', Icons.tune_rounded, ['general', 'classic', 'preferences', 'identity', 'behavior']),
  _SettingsSectionDef('usage', 'Usage & sign-in', Icons.bar_chart_rounded, ['usage', 'account', 'sign in', 'sign out', 'tokens', 'limits']),
  _SettingsSectionDef('voice', 'Voice & speech', Icons.mic_none_rounded, ['voice', 'speech', 'dictation', 'read aloud', 'speak', 'audio']),
  _SettingsSectionDef('models', 'Models & endpoints', Icons.memory_rounded, ['models', 'endpoint', 'thinking', 'effort', 'style', 'max tokens', 'auto']),
  _SettingsSectionDef('transfer', 'Import & export', Icons.swap_vert_rounded, ['import', 'export', 'backup', 'template', 'claude code', 'json', 'adm', 'plist']),
  _SettingsSectionDef('remote', 'Remote control', Icons.settings_remote_rounded, ['remote', 'pairing', 'code', 'host', 'mobile']),
  _SettingsSectionDef('enterprise', 'Enterprise', Icons.business_rounded, ['enterprise', 'policy', 'managed', 'organization', 'compliance']),
  _SettingsSectionDef('diagnostics', 'Diagnostics', Icons.build_outlined, ['diagnostics', 'logs', 'cache', 'reset', 'maintenance', 'engine', 'debug']),
  _SettingsSectionDef('about', 'About', Icons.info_outline_rounded, ['about', 'version', 'links', 'engine', 'updates']),
];

const List<List<String>> _navGroups = [
  ['account', 'billing'],
  ['appearance', 'instructions', 'tools', 'notifications', 'privacy', 'wellbeing'],
  ['plugins', 'code', 'desktop'],
];

const List<String> _advancedIds = ['general', 'usage', 'voice', 'models', 'transfer', 'remote', 'enterprise', 'diagnostics', 'about'];

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final TextEditingController _nameCtl;
  late final TextEditingController _instructionsCtl;
  late final TextEditingController _workspaceCtl;
  late final TextEditingController _maxTokensCtl;

  String _section = 'account';
  String _query = '';
  bool _saving = false;
  bool _showAdvanced = false;

  // Official settings toggles that are UI-local in the local clone.
  bool _greetByName = true;
  bool _includeSensitiveMemory = false;
  bool _chartsInChat = true;
  bool _createFiles = true;
  bool _cloudSandbox = false;
  bool _pushFinished = true;
  bool _pushQuestions = true;
  bool _emailMentions = true;
  bool _emailComments = true;
  bool _emailArtifacts = true;
  bool _locationMetadata = true;
  bool _helpImproveModels = false;
  bool _popupsAutoDismiss = true;
  bool _dynamicConversations = true;
  String _workDescription = 'Personal';
  String _transcriptWidth = 'Narrow';
  String _responseFont = 'Match interface';
  String _motionMode = 'System';
  String _contrastMode = 'System';
  String _micSource = 'Same as system';
  String _spokenLanguage = 'Auto';
  String _dictationLanguage = 'Auto';
  String _breakEvery = '?';
  String _breakLength = '?';
  final Set<int> _quietDays = {};

  double? _zoomDraft;
  double? _maxTokensDraft;
  String _templateFormat = 'json';

  Map<String, dynamic> _remote = {};
  bool _remoteLoading = false;
  bool _remoteBusy = false;
  String? _remoteError;

  Map<String, dynamic> _policy = {};
  bool _policyLoading = false;
  String? _policyError;

  bool _speakBusy = false;
  bool _listenBusy = false;
  bool _diagBusy = false;
  bool _updateBusy = false;
  bool _cacheBusy = false;
  bool _resetBusy = false;
  bool _accountBusy = false;
  bool _claudeImportBusy = false;
  bool _exportBusy = false;

  @override
  void initState() {
    super.initState();
    final state = AppScope.of(context, listen: false);
    final acctName = _firstString(state.account, ['name', 'display_name', 'full_name'], '');
    _nameCtl = TextEditingController(text: acctName.isNotEmpty ? acctName : state.settings.displayName);
    _instructionsCtl = TextEditingController(text: state.settings.customInstructions);
    _workspaceCtl = TextEditingController(text: state.settings.defaultWorkspace);
    _maxTokensCtl = TextEditingController(text: '${state.settings.maxTokens}');
    final requested = state.settingsInitialTab;
    if (requested != null && _sections.any((e) => e.id == requested)) {
      _section = requested;
    }
    state.settingsInitialTab = null;
    unawaited(_loadRemote());
    unawaited(_loadPolicy());
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _instructionsCtl.dispose();
    _workspaceCtl.dispose();
    _maxTokensCtl.dispose();
    super.dispose();
  }

  void _syncControllers(AppState state) {
    final s = state.settings;
    _nameCtl.text = s.displayName;
    _instructionsCtl.text = s.customInstructions;
    _workspaceCtl.text = s.defaultWorkspace;
    _maxTokensCtl.text = '${s.maxTokens}';
    _maxTokensDraft = null;
    _zoomDraft = null;
  }

  Future<void> _patch(Map<String, dynamic> patch, {String? toast}) async {
    final state = AppScope.of(context, listen: false);
    try {
      await state.updateSettings(patch);
      if (toast != null && mounted) showToast(context, toast);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  // ignore: unused_element
  Future<void> _resetDefaults() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset settings to defaults?'),
        content: const SizedBox(
          width: 420,
          child: Text('This restores all preferences, appearance, language, tools, voice, desktop, and model defaults. Your conversations, plugins, skills, and account are not deleted.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset defaults')),
        ],
      ),
    );
    if (ok != true) return;
    await _patch({
      'theme': 'system',
      'display_name': 'there',
      'custom_instructions': '',
      'memory_enabled': true,
      'send_on_enter': true,
      'show_thinking': true,
      'default_thinking': false,
      'default_effort': 'medium',
      'enable_fetch_url': true,
      'show_tool_details': true,
      'computer_use_enabled': false,
      'language': 'en',
      'font_size': 'medium',
      'density': 'comfortable',
      'show_tray': true,
      'notifications_enabled': true,
      'startup_on_login': false,
      'hardware_acceleration': true,
      'spell_check': true,
      'zoom_level': 100,
      'web_search_enabled': true,
      'deep_research_enabled': true,
      'voice_enabled': true,
      'dictation_enabled': false,
      'read_aloud_enabled': true,
      'remote_control_enabled': false,
      'telemetry_enabled': false,
      'beta_features': false,
      'default_style': 'normal',
      'auto_model_selection': false,
      'max_tokens': 8192,
      'code_mode_enabled': false,
      'auto_update': true,
      'update_channel': 'stable',
      'default_workspace': '',
      'reduce_motion': false,
      'high_contrast': false,
      'editor_word_wrap': true,
      'sidebar_visible': true,
      'show_usage': true,
    }, toast: 'Settings reset to defaults');
    if (mounted) {
      final state = AppScope.of(context, listen: false);
      setState(() => _syncControllers(state));
    }
  }

  Future<void> _toggleComputerUse(BuildContext context, bool value) async {
    if (value) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enable computer use?'),
          content: const SizedBox(
            width: 460,
            child: Text(
              'Claude will be able to take screenshots of your entire desktop and control the mouse, keyboard and (if granted) the clipboard through the Computer Use MCP server.\n\n'
              'Safeguards:\n'
              '• Computer use tools are only given to chats whose permission mode is set to Full access.\n'
              '• Each session must call request_access for the applications it wants to use.\n'
              '• Screenshots are stored in the conversation history and sent to your configured model endpoint.\n\n'
              'You can turn this off again at any time.',
              style: TextStyle(fontSize: 13.5, height: 1.45),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enable computer use')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _patch({'computer_use_enabled': value}, toast: value ? 'Computer use enabled — switch a chat to Full access to use it' : 'Computer use disabled');
  }

  // ---------------------------------------------------------------------------
  // Remote status / enterprise policy loaders
  // ---------------------------------------------------------------------------

  Future<void> _loadRemote() async {
    final state = AppScope.of(context, listen: false);
    if (mounted) {
      setState(() {
        _remoteLoading = true;
        _remoteError = null;
      });
    }
    try {
      final res = await state.remoteStatus();
      if (mounted) setState(() => _remote = res);
    } catch (e) {
      if (mounted) setState(() => _remoteError = '$e');
    } finally {
      if (mounted) setState(() => _remoteLoading = false);
    }
  }

  Future<void> _toggleRemote(bool enabled) async {
    if (_remoteBusy) return;
    setState(() => _remoteBusy = true);
    final state = AppScope.of(context, listen: false);
    try {
      final res = await state.toggleRemote(enabled);
      if (mounted) {
        setState(() {
          _remote = {..._remote, ...res};
          _remoteError = null;
        });
        if (!res.containsKey('pairing_code') && !res.containsKey('pair_code') && !res.containsKey('code')) {
          await _loadRemote();
        }
        if (mounted) showToast(context, enabled ? 'Remote control enabled' : 'Remote control disabled');
      }
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _remoteBusy = false);
    }
  }

  Future<void> _loadPolicy() async {
    final state = AppScope.of(context, listen: false);
    if (mounted) {
      setState(() {
        _policyLoading = true;
        _policyError = null;
      });
    }
    try {
      final res = await state.enterprisePolicy();
      if (mounted) setState(() => _policy = res);
    } catch (e) {
      if (mounted) setState(() => _policyError = '$e');
    } finally {
      if (mounted) setState(() => _policyLoading = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final s = state.settings;
    final visible = _visibleSections;
    return Column(
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.fromLTRB(22, 0, 12, 0),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.55)))),
          child: Row(
            children: [
              Text('Settings', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text)),
              const Spacer(),
              InkWell(
                onTap: () => state.setSection('chat'),
                borderRadius: BorderRadius.circular(8),
                child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.close_rounded, size: 20, color: c.muted)),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 660;
              final content = SingleChildScrollView(
                key: PageStorageKey('settings-$_section'),
                padding: EdgeInsets.fromLTRB(wide ? 28 : 20, 16, wide ? 28 : 20, 28),
                child: _buildSection(context, state, c, s),
              );
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 218,
                      decoration: BoxDecoration(border: Border(right: BorderSide(color: c.border.withValues(alpha: 0.55)))),
                      child: _buildNavPanel(context, c, visible),
                    ),
                    Expanded(child: content),
                  ],
                );
              }
              return Column(
                children: [
                  Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 6), child: _searchField(c)),
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      children: visible
                          .map((sec) => Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: _navTile(c, sec, horizontal: true),
                              ))
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Expanded(child: content),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  List<_SettingsSectionDef> get _visibleSections {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _sections;
    return _sections.where((sec) {
      return sec.title.toLowerCase().contains(q) || sec.keywords.any((k) => k.contains(q));
    }).toList();
  }

  Widget _searchField(AppColors c) {
    return SizedBox(
      height: 34,
      child: TextField(
        onChanged: (v) => setState(() => _query = v),
        decoration: InputDecoration(
          hintText: 'Search',
          hintStyle: TextStyle(fontSize: 13, color: c.muted),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: c.muted),
          prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
          isDense: true,
          filled: true,
          fillColor: c.card,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        ),
        style: TextStyle(fontSize: 13, color: c.text),
      ),
    );
  }

  Widget _buildNavPanel(BuildContext context, AppColors c, List<_SettingsSectionDef> visible) {
    final byId = {for (final s in visible) s.id: s};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 8), child: _searchField(c)),
        Expanded(
          child: visible.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('No settings match "${_query.trim()}".', style: TextStyle(fontSize: 12.5, color: c.faint)),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                  children: [
                    for (var g = 0; g < _navGroups.length; g++) ...[
                      if (g > 0 && _navGroups[g].any(byId.containsKey))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                          child: Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                        ),
                      for (final id in _navGroups[g])
                        if (byId[id] != null) _navTile(c, byId[id]!),
                    ],
                    if (visible.any((s) => _advancedIds.contains(s.id))) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                        child: Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                      ),
                      HoverBuilder(
                        onTap: () => setState(() => _showAdvanced = !_showAdvanced),
                        builder: (context, hovering) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(color: hovering ? c.card.withValues(alpha: 0.6) : Colors.transparent, borderRadius: BorderRadius.circular(9)),
                          child: Row(
                            children: [
                              Icon(Icons.tune_rounded, size: 17, color: c.muted),
                              const SizedBox(width: 10),
                              Expanded(child: Text('Advanced', style: TextStyle(fontSize: 13.5, color: c.muted))),
                              Icon(_showAdvanced ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 17, color: c.faint),
                            ],
                          ),
                        ),
                      ),
                      if (_showAdvanced || _advancedIds.contains(_section))
                        for (final id in _advancedIds)
                          if (byId[id] != null) _navTile(c, byId[id]!),
                    ],
                  ],
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          child: InkWell(
            onTap: () => openExternalUrl(context, 'https://console.anthropic.com/settings/keys'),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  Text('API keys', style: TextStyle(fontSize: 13.5, color: c.text)),
                  const Spacer(),
                  Icon(Icons.open_in_new_rounded, size: 14, color: c.muted),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _navTile(AppColors c, _SettingsSectionDef sec, {bool horizontal = false}) {
    final sel = _section == sec.id;
    return HoverBuilder(
      onTap: () => setState(() => _section = sec.id),
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: EdgeInsets.only(bottom: horizontal ? 0 : 1),
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: horizontal ? 7 : 6),
        decoration: BoxDecoration(
          color: sel ? c.cardHover : (hovering ? c.card.withValues(alpha: 0.6) : Colors.transparent),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: horizontal ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Icon(sec.icon, size: 17, color: sel ? c.text : c.muted),
            const SizedBox(width: 10),
            Text(
              sec.title,
              style: TextStyle(fontSize: 13.5, fontWeight: sel ? FontWeight.w600 : FontWeight.w400, color: c.text),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return switch (_section) {
      'account' => _profileSection(context, state, c, s),
      'billing' => _billingSection(context, state, c, s),
      'appearance' => _appearanceSection(context, state, c, s),
      'instructions' => _instructionsSection(context, state, c, s),
      'tools' => _toolsSection(context, state, c, s),
      'notifications' => _notificationsSection(context, state, c, s),
      'privacy' => _privacySection(context, state, c, s),
      'wellbeing' => _wellbeingSection(context, state, c, s),
      'plugins' => _SettingsPluginsPanel(state: state),
      'code' => _codeSection(context, state, c, s),
      'desktop' => _desktopSection(context, state, c, s),
      'general' => _generalSection(context, state, c, s),
      'usage' => _accountSection(context, state, c, s),
      'voice' => _voiceSection(context, state, c, s),
      'models' => _modelsSection(context, state, c, s),
      'remote' => _remoteSection(context, state, c, s),
      'transfer' => _transferSection(context, state, c, s),
      'enterprise' => _enterpriseSection(context, state, c, s),
      'diagnostics' => _diagnosticsSection(context, state, c, s),
      'about' => _aboutSection(context, state, c, s),
      _ => _profileSection(context, state, c, s),
    };
  }

  // ---------------------------------------------------------------------------
  // Shared flat settings rows (official modal look)
  // ---------------------------------------------------------------------------

  Widget _settingTitle(AppColors c, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
    );
  }

  Widget _flatRow(AppColors c, String title, {String? subtitle, Widget? trailing, bool divider = true}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: divider ? Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.5))) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(title, style: TextStyle(fontSize: 13.5, color: c.text)),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(subtitle, style: TextStyle(fontSize: 12, color: c.muted, height: 1.42)),
                  ),
              ],
            ),
          ),
          if (trailing != null) Padding(padding: const EdgeInsets.only(left: 14), child: trailing),
        ],
      ),
    );
  }

  Widget _toggle(bool value, ValueChanged<bool> onChanged) {
    return Transform.scale(
      scale: 0.86,
      child: Switch(
        value: value,
        onChanged: onChanged,
        activeThumbColor: Colors.white,
        activeTrackColor: const Color(0xFF2F7DF6),
        inactiveThumbColor: Colors.white,
        inactiveTrackColor: const Color(0xFFD6D3CC),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }

  Widget _select(AppColors c, String value, List<String> options, ValueChanged<String> onChanged) {
    return PopupMenuButton<String>(
      tooltip: value,
      offset: const Offset(0, 30),
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      onSelected: onChanged,
      itemBuilder: (ctx) => [
        for (final o in options)
          PopupMenuItem(
            value: o,
            height: 34,
            child: Row(
              children: [
                SizedBox(width: 18, child: o == value ? Icon(Icons.check_rounded, size: 14, color: c.accent) : null),
                Text(o, style: TextStyle(fontSize: 13, color: c.text)),
              ],
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: TextStyle(fontSize: 13, color: c.text)),
          const SizedBox(width: 3),
          Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: c.muted),
        ],
      ),
    );
  }

  Widget _pillButton(BuildContext context, AppColors c, String label, {VoidCallback? onTap}) {
    return HoverBuilder(
      onTap: onTap,
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: hovering ? c.cardHover : c.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.border.withValues(alpha: 0.65)),
        ),
        alignment: Alignment.center,
        child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Official: Account / Profile
  // ---------------------------------------------------------------------------

  Widget _profileSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final raw = state.account;
    final name = _firstString(raw, ['name', 'display_name', 'full_name'], s.displayName.isEmpty ? 'Local User' : s.displayName);
    final org = _firstString(raw, ['organization', 'org', 'organization_name'], 'Personal');
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    final callName = (s.displayName.isNotEmpty && s.displayName.toLowerCase() != 'there') ? s.displayName : name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Profile'),
        _flatRow(
          c,
          'Profile photo',
          trailing: InkWell(
            onTap: () => _accountDialog(context, state, edit: true),
            borderRadius: BorderRadius.circular(18),
            child: Container(
              width: 34,
              height: 34,
              decoration: const BoxDecoration(color: Color(0xFF6C5DD3), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(initial, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
          ),
        ),
        _flatRow(
          c,
          'Full name',
          trailing: SizedBox(
            width: 220,
            height: 34,
            child: TextField(
              controller: _nameCtl,
              textAlign: TextAlign.left,
              style: TextStyle(fontSize: 13, color: c.text),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: c.card,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              ),
              onSubmitted: (v) => _saveAccountName(context, state, v.trim().isEmpty ? 'there' : v.trim()),
            ),
          ),
        ),
        _flatRow(
          c,
          'What should Claude call you?',
          trailing: SizedBox(
            width: 220,
            child: TextFormField(
              key: ValueKey('call-name-$callName'),
              initialValue: callName,
              style: TextStyle(fontSize: 13, color: c.text),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: c.card,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              ),
              onFieldSubmitted: (v) => _patch({'display_name': v.trim().isEmpty ? 'there' : v.trim()}, toast: 'Preferred name updated'),
            ),
          ),
        ),
        _flatRow(
          c,
          'Greet you by name in this app',
          trailing: _toggle(_greetByName, (v) => setState(() => _greetByName = v)),
        ),
        _flatRow(
          c,
          'What best describes your work?',
          trailing: _select(c, _workDescription, const ['Personal', 'Work', 'Student', 'Research', 'Other'], (v) => setState(() => _workDescription = v)),
        ),
        _flatRow(
          c,
          'Organization ID',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(org == 'Personal' ? 'Personal workspace' : org, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.muted)),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: org));
                  if (context.mounted) showToast(context, 'Organization ID copied');
                },
                borderRadius: BorderRadius.circular(6),
                child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.copy_rounded, size: 14, color: c.muted)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _settingTitle(c, 'Two-step verification'),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('We’ll text a code to your phone to confirm it’s you when you sign in.', style: TextStyle(fontSize: 12.5, color: c.muted)),
        ),
        _flatRow(
          c,
          'Text message codes',
          subtitle: 'Off',
          trailing: _pillButton(
            context,
            c,
            'Set up',
            onTap: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Two-step verification'),
                content: const SizedBox(width: 380, child: Text('Two-step verification is managed by your Claude account. This local clone stores your profile on this computer and does not send text messages.')),
                actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _flatRow(
          c,
          'Where you’re logged in',
          trailing: _pillButton(
            context,
            c,
            'Log out of all devices',
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Log out of all devices?'),
                  content: const Text('You will need to sign in again on every device. The local engine keeps its account unless you reset app data.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
                  ],
                ),
              );
              if (ok == true && context.mounted) showToast(context, 'Local clone session stays signed in. Use Diagnostics to reset app data.');
            },
          ),
          divider: false,
        ),
      ],
    );
  }

  Future<void> _saveAccountName(BuildContext context, AppState state, String name) async {
    try {
      await state.api.post('/api/account/sign-in', {
        'name': name,
        'email': _firstString(state.account, ['email', 'mail'], 'local@claude.local'),
        'update': true,
      });
      await state.loadAccount();
      await _patch({'display_name': name}, toast: 'Name updated');
      if (mounted) _syncControllers(state);
    } catch (e) {
      await _patch({'display_name': name}, toast: 'Name updated');
    }
  }

  // ---------------------------------------------------------------------------
  // Official: Billing
  // ---------------------------------------------------------------------------

  Widget _billingSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final plan = _firstString(state.account, ['plan', 'tier', 'subscription'], 'Free');
    final isFree = plan.toLowerCase() == 'free';
    const features = [
      'Chat on web, iOS, Android, and on your desktop',
      'Generate code and visualize data',
      'Write, edit, and create content',
      'Ability to search the web',
      'Memory across conversations',
      'Create files and execute code',
      'Unlock more from Claude with desktop extensions',
      'Connect Slack and Google Workspace services',
      'Integrate any context or tool through connectors with remote MCP',
      'Extended thinking for complex work',
      'Claude Design, Slides, and Docs',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.local_florist_outlined, size: 40, color: c.text),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${_cap(plan)} plan', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
                  const SizedBox(height: 3),
                  Text(isFree ? 'Try Claude' : 'Manage your subscription', style: TextStyle(fontSize: 13, color: c.muted)),
                ],
              ),
            ),
            HoverBuilder(
              onTap: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Plans'),
                  content: const SizedBox(
                    width: 400,
                    child: Text('Pro, Max, and Ultra plans are managed by Anthropic. In this local clone every Code, Cowork, model, and artifact feature is already unlocked — there is nothing to upgrade.'),
                  ),
                  actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
                ),
              ),
              builder: (context, hovering) => Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: (c.isDark ? c.accent : const Color(0xFF141413)).withValues(alpha: hovering ? 0.86 : 1), borderRadius: BorderRadius.circular(9)),
                alignment: Alignment.center,
                child: const Text('Upgrade plan', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        for (final f in features)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.check_rounded, size: 15, color: c.muted)),
                const SizedBox(width: 9),
                Expanded(child: Text(f, style: TextStyle(fontSize: 13, color: c.text))),
              ],
            ),
          ),
      ],
    );
  }

  String _cap(String v) => v.isEmpty ? v : v[0].toUpperCase() + v.substring(1);

  // ---------------------------------------------------------------------------
  // Official: Appearance
  // ---------------------------------------------------------------------------

  Widget _appearanceSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final theme = const ['system', 'light', 'dark'].contains(s.theme) ? s.theme : 'light';
    Widget themeButton(String value, IconData icon) {
      final sel = theme == value;
      return InkWell(
        onTap: () => _patch({'theme': value}),
        borderRadius: BorderRadius.circular(7),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 28,
          height: 24,
          decoration: BoxDecoration(color: sel ? c.surface : Colors.transparent, borderRadius: BorderRadius.circular(6), boxShadow: sel ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4, offset: const Offset(0, 1))] : null),
          alignment: Alignment.center,
          child: Icon(icon, size: 15, color: sel ? c.text : c.muted),
        ),
      );
    }

    final fontLabel = s.fontSize == 'small' ? 'Compact' : (s.fontSize == 'large' ? 'Large' : 'Default · System');
    final zoomLabel = '${s.zoomLevel}%';
    final lang = _kLocales.any((e) => e.$1 == s.language) ? _kLocales.firstWhere((e) => e.$1 == s.language).$2 : 'English';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'General'),
        _flatRow(
          c,
          'Theme',
          trailing: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                themeButton('system', Icons.desktop_windows_outlined),
                themeButton('light', Icons.wb_sunny_outlined),
                themeButton('dark', Icons.dark_mode_outlined),
              ],
            ),
          ),
        ),
        _flatRow(
          c,
          'Interface font',
          trailing: _select(c, fontLabel, const ['Default · System', 'Compact', 'Large'], (v) => _patch({'font_size': v == 'Compact' ? 'small' : (v == 'Large' ? 'large' : 'medium')})),
        ),
        _flatRow(c, 'Response font', trailing: _select(c, _responseFont, const ['Match interface', 'Serif', 'Sans-serif'], (v) => setState(() => _responseFont = v))),
        _flatRow(c, 'Transcript width', trailing: _select(c, _transcriptWidth, const ['Narrow', 'Standard', 'Wide'], (v) => setState(() => _transcriptWidth = v))),
        _flatRow(
          c,
          'Zoom',
          trailing: _select(c, zoomLabel, const ['75%', '90%', '100%', '110%', '125%', '150%'], (v) => _patch({'zoom_level': int.tryParse(v.replaceAll('%', '')) ?? 100})),
        ),
        _flatRow(
          c,
          'Language',
          trailing: _select(c, lang, _kLocales.take(12).map((e) => e.$2).toList(), (v) {
            final match = _kLocales.where((e) => e.$2 == v).firstOrNull;
            if (match != null) _patch({'language': match.$1});
          }),
        ),
        const SizedBox(height: 20),
        _settingTitle(c, 'Accessibility'),
        _flatRow(
          c,
          'Motion',
          trailing: _select(c, _motionMode, const ['System', 'Reduced'], (v) {
            setState(() => _motionMode = v);
            _patch({'reduce_motion': v == 'Reduced'});
          }),
        ),
        _flatRow(
          c,
          'Contrast',
          trailing: _select(c, _contrastMode, const ['System', 'High'], (v) {
            setState(() => _contrastMode = v);
            _patch({'high_contrast': v == 'High'});
          }),
        ),
        _flatRow(c, 'Popups', trailing: _select(c, _popupsAutoDismiss ? 'Auto-dismiss' : 'Keep open', const ['Auto-dismiss', 'Keep open'], (v) => setState(() => _popupsAutoDismiss = v == 'Auto-dismiss'))),
        _flatRow(
          c,
          'Dynamic conversations (virtualization)',
          subtitle: 'Screen readers can’t reach unloaded messages. To access the full outline of any conversation, press Ctrl K and search.',
          trailing: _toggle(_dynamicConversations, (v) => setState(() => _dynamicConversations = v)),
          divider: false,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Official: Notifications
  // ---------------------------------------------------------------------------

  Widget _notificationsSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Push notifications'),
        _flatRow(c, 'Finished responses', trailing: _toggle(_pushFinished, (v) => setState(() => _pushFinished = v))),
        _flatRow(c, 'Questions and permission requests in chats and meetings', trailing: _toggle(_pushQuestions, (v) => setState(() => _pushQuestions = v))),
        const SizedBox(height: 20),
        _settingTitle(c, 'Email notifications'),
        _flatRow(c, 'Mentions and replies', trailing: _toggle(_emailMentions, (v) => setState(() => _emailMentions = v))),
        _flatRow(
          c,
          'Comments on your artifacts',
          subtitle: 'When someone comments on an artifact you own, even if you’re not mentioned. Matches your “Mentions and replies” setting until you change it.',
          trailing: _toggle(_emailComments, (v) => setState(() => _emailComments = v)),
        ),
        _flatRow(c, 'Artifacts shared with you', trailing: _toggle(_emailArtifacts, (v) => setState(() => _emailArtifacts = v)), divider: false),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Official: Privacy
  // ---------------------------------------------------------------------------

  Widget _privacySection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Privacy'),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            'Anthropic believes in transparent data practices. Learn how your information is protected when using Anthropic products, and visit our Privacy Center and Privacy Policy for more details.',
            style: TextStyle(fontSize: 13, color: c.text.withValues(alpha: 0.86), height: 1.45),
          ),
        ),
        _flatRow(c, 'How we protect your data', trailing: Icon(Icons.chevron_right_rounded, size: 18, color: c.muted)),
        _flatRow(c, 'How we use your data', trailing: Icon(Icons.chevron_right_rounded, size: 18, color: c.muted)),
        const SizedBox(height: 20),
        _settingTitle(c, 'Preferences'),
        _flatRow(
          c,
          'Location metadata',
          subtitle: 'Uses your city or region to improve product experiences. Learn more',
          trailing: _toggle(_locationMetadata, (v) => setState(() => _locationMetadata = v)),
        ),
        _flatRow(
          c,
          'Your privacy choices',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('All cookies on', style: TextStyle(fontSize: 12.5, color: c.text)),
              const SizedBox(width: 10),
              _pillButton(context, c, 'Manage', onTap: () => showToast(context, 'Cookie preferences are managed by your browser and Claude account.')),
            ],
          ),
        ),
        _flatRow(
          c,
          'Help improve our AI models',
          subtitle: 'Allow the use of your chats and coding sessions to train and improve Anthropic AI models. Learn more.',
          trailing: _toggle(_helpImproveModels, (v) => setState(() => _helpImproveModels = v)),
        ),
        const SizedBox(height: 20),
        _settingTitle(c, 'Your data'),
        _flatRow(
          c,
          'Export data',
          trailing: _pillButton(context, c, 'Export data', onTap: () => _exportAll(state)),
          divider: false,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Official: Wellbeing
  // ---------------------------------------------------------------------------

  Widget _wellbeingSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    const days = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Time and focus'),
        _flatRow(
          c,
          'Break reminders',
          subtitle: 'Get a nudge to take a break from Claude. You can snooze or adjust anytime.',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _select(c, _breakEvery, const ['—', '15 min', '30 min', '1 hour'], (v) => setState(() => _breakEvery = v)),
              const SizedBox(width: 6),
              _select(c, _breakLength, const ['—', '5 min', '10 min', '15 min'], (v) => setState(() => _breakLength = v)),
            ],
          ),
        ),
        _flatRow(
          c,
          'Quiet hours',
          subtitle: 'Set time limits for Claude. You can dismiss or adjust anytime.',
          trailing: const SizedBox.shrink(),
          divider: false,
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              for (var i = 0; i < days.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => setState(() {
                      if (!_quietDays.add(i)) _quietDays.remove(i);
                    }),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: _quietDays.contains(i) ? c.text : c.card,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(days[i], style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: _quietDays.contains(i) ? c.surface : c.muted)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _settingTitle(c, 'Reflect'),
        _flatRow(
          c,
          'Your report',
          subtitle: 'Look back on what you used Claude for and how you worked with it.',
          trailing: _pillButton(
            context,
            c,
            'View',
            onTap: () {
              final chats = state.conversations.length;
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Your report'),
                  content: Text('You have $chats conversation${chats == 1 ? '' : 's'} on this computer. Keep taking breaks and working at a sustainable pace.'),
                  actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
                ),
              );
            },
          ),
          divider: false,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // General
  // ---------------------------------------------------------------------------
  // ---------------------------------------------------------------------------
  // General
  // ---------------------------------------------------------------------------

  Widget _generalSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final lang = _kLocales.any((e) => e.$1 == s.language) ? s.language : 'en';
    final zoom = (_zoomDraft ?? s.zoomLevel.toDouble()).clamp(50.0, 200.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Appearance & accessibility', Icons.palette_outlined, [
          _row(c, 'Theme', 'Choose light, dark, or follow the system appearance.', _themeSwitch(context, c, s.theme)),
          const _Gap(),
          _row(c, 'Language', 'Language used by the desktop interface and responses.', SizedBox(
            width: 230,
            child: DropdownButtonFormField<String>(
              key: ValueKey('lang-$lang'),
              initialValue: lang,
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
              items: _kLocales.map((e) => DropdownMenuItem<String>(value: e.$1, child: Text('${e.$2} · ${e.$1}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))).toList(),
              onChanged: (v) => _patch({'language': v}),
            ),
          )),
          const _Gap(),
          _row(c, 'Font size', 'Text size across the app.', SizedBox(
            width: 160,
            child: DropdownButtonFormField<String>(
              key: ValueKey('font-${s.fontSize}'),
              initialValue: const ['small', 'medium', 'large'].contains(s.fontSize) ? s.fontSize : 'medium',
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
              items: const [
                DropdownMenuItem(value: 'small', child: Text('Small', style: TextStyle(fontSize: 13))),
                DropdownMenuItem(value: 'medium', child: Text('Medium', style: TextStyle(fontSize: 13))),
                DropdownMenuItem(value: 'large', child: Text('Large', style: TextStyle(fontSize: 13))),
              ],
              onChanged: (v) => _patch({'font_size': v}),
            ),
          )),
          const _Gap(),
          _row(c, 'Density', 'Comfortable spacing or a denser layout.', SizedBox(
            width: 160,
            child: DropdownButtonFormField<String>(
              key: ValueKey('density-${s.density}'),
              initialValue: const ['comfortable', 'compact'].contains(s.density) ? s.density : 'comfortable',
              isExpanded: true,
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
              items: const [
                DropdownMenuItem(value: 'comfortable', child: Text('Comfortable', style: TextStyle(fontSize: 13))),
                DropdownMenuItem(value: 'compact', child: Text('Compact', style: TextStyle(fontSize: 13))),
              ],
              onChanged: (v) => _patch({'density': v}),
            ),
          )),
          const _Gap(),
          _row(
            c,
            'Zoom level',
            'Scale the whole interface (50–200%).',
            SizedBox(
              width: 230,
              child: Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: zoom,
                      min: 50,
                      max: 200,
                      divisions: 30,
                      onChanged: (v) => setState(() => _zoomDraft = v),
                      onChangeEnd: (v) async {
                        final n = v.round();
                        await _patch({'zoom_level': n});
                        if (mounted) setState(() => _zoomDraft = null);
                      },
                    ),
                  ),
                  SizedBox(width: 40, child: Text('${zoom.round()}%', textAlign: TextAlign.end, style: TextStyle(fontSize: 12, color: c.muted))),
                ],
              ),
            ),
          ),
          const _Gap(),
          _row(c, 'Reduce motion', 'Minimize animations and transitions.', Switch(value: s.reduceMotion, onChanged: (v) => _patch({'reduce_motion': v}))),
          const _Gap(),
          _row(c, 'High contrast', 'Increase contrast for text and borders.', Switch(value: s.highContrast, onChanged: (v) => _patch({'high_contrast': v}, toast: v ? 'High contrast enabled' : 'High contrast disabled'))),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Identity & language', Icons.badge_outlined, [
          _row(
            c,
            'What should Claude call you?',
            'Used in the greeting and system prompt.',
            SizedBox(
              width: 210,
              child: TextField(
                controller: _nameCtl,
                textAlign: TextAlign.end,
                decoration: const InputDecoration(hintText: 'there'),
                onSubmitted: (v) => _patch({'display_name': v.trim().isEmpty ? 'there' : v.trim()}, toast: 'Name updated'),
              ),
            ),
          ),
          const _Gap(),
          _row(c, 'Spell check', 'Underline misspelled words in text fields.', Switch(value: s.spellCheck, onChanged: (v) => _patch({'spell_check': v}))),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Behavior', Icons.tune_rounded, [
          _row(c, 'Sidebar visible', 'Show the conversation sidebar by default.', Switch(value: s.sidebarVisible, onChanged: (v) => _patch({'sidebar_visible': v}))),
          const _Gap(),
          _row(c, 'Show usage', 'Show the usage indicator in the sidebar.', Switch(value: s.showUsage, onChanged: (v) => _patch({'show_usage': v}))),
          const _Gap(),
          _row(c, 'Send with Enter', 'When off, use the send button or ⌘/Ctrl+Enter.', Switch(value: s.sendOnEnter, onChanged: (v) => _patch({'send_on_enter': v}))),
        ]),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Account & usage
  // ---------------------------------------------------------------------------

  Widget _accountSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final rawAccount = state.account;
    final nested = rawAccount['account'] ?? rawAccount['user'] ?? rawAccount['profile'];
    final account = nested is Map ? <String, dynamic>{...rawAccount, ...Map<String, dynamic>.from(nested)} : rawAccount;
    final name = _firstString(account, ['name', 'display_name', 'full_name'], s.displayName);
    final email = _firstString(account, ['email', 'mail'], '');
    final plan = _firstString(account, ['plan', 'tier', 'subscription'], 'Free');
    final org = _firstString(account, ['organization', 'org', 'organization_name', 'company'], '');
    final signedIn = account['signed_in'] is bool ? account['signed_in'] as bool : (email.isNotEmpty || name != s.displayName && name.isNotEmpty);
    final usage = state.usage;
    final limitsRaw = usage['limits'];
    final limits = limitsRaw is Map ? Map<String, dynamic>.from(limitsRaw) : <String, dynamic>{};
    final messagesToday = _numFrom(usage, ['messages_today', 'today_messages', 'messagesToday']);
    final messagesTotal = _numFrom(usage, ['messages_total', 'total_messages', 'messagesTotal']);
    final inputTokens = _numFrom(usage, ['input_tokens', 'tokens_in', 'inputTokens']);
    final outputTokens = _numFrom(usage, ['output_tokens', 'tokens_out', 'outputTokens']);
    final totalTokens = _numFrom(usage, ['total_tokens', 'tokens_total', 'tokens']) != 0
        ? _numFrom(usage, ['total_tokens', 'tokens_total', 'tokens'])
        : inputTokens + outputTokens;
    final conversations = _numFrom(usage, ['conversations', 'conversation_count', 'chats']);

    double? limitFor(List<String> keys) {
      for (final k in keys) {
        final v = limits[k] ?? usage[k];
        if (v is num && v > 0) return v.toDouble();
      }
      return null;
    }

    final messagesLimit = limitFor(['messages_per_day', 'daily_messages', 'messages_daily', 'messages_limit', 'daily_message_limit']);
    final tokensLimit = limitFor(['tokens_per_day', 'daily_tokens', 'tokens_limit', 'token_limit', 'monthly_tokens', 'total_tokens_limit']);
    final conversationsLimit = limitFor(['conversations_limit', 'max_conversations', 'conversations_per_day']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Account', Icons.person_outline_rounded, [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle, border: Border.all(color: c.accent.withValues(alpha: 0.35))),
                alignment: Alignment.center,
                child: Text(
                  (name.isNotEmpty ? name : '?').substring(0, 1).toUpperCase(),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.accent),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(name.isEmpty ? 'Local user' : name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
                        Pill(plan, color: c.accent, fontSize: 10.5),
                        Pill(signedIn ? 'Signed in' : 'Local / signed out', color: signedIn ? c.success : c.muted, fontSize: 10.5),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(email.isEmpty ? 'No email address on file' : email, style: TextStyle(fontSize: 12.5, color: c.muted)),
                    if (org.isNotEmpty) Text(org, style: TextStyle(fontSize: 11.5, color: c.faint)),
                  ],
                ),
              ),
              if (_accountBusy)
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _accountBusy ? null : () => _accountDialog(context, state, edit: true),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text('Edit profile'),
              ),
              if (!signedIn)
                FilledButton.icon(
                  onPressed: _accountBusy ? null : () => _accountDialog(context, state, edit: false),
                  icon: const Icon(Icons.login_rounded, size: 15),
                  label: const Text('Sign in'),
                )
              else
                OutlinedButton.icon(
                  onPressed: _accountBusy ? null : () => _accountDialog(context, state, edit: false),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 15),
                  label: const Text('Sign in with another account'),
                ),
              OutlinedButton.icon(
                onPressed: _accountBusy ? null : () => _signOut(context, state),
                icon: const Icon(Icons.logout_rounded, size: 15),
                label: const Text('Sign out'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Account profiles are stored locally on this computer. No data leaves your machine unless a configured model endpoint or tool sends it.',
            style: TextStyle(fontSize: 11.8, color: c.faint, height: 1.4),
          ),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Usage', Icons.bar_chart_rounded, [
          Row(
            children: [
              Expanded(child: Text('Usage for this local account.', style: TextStyle(fontSize: 12.5, color: c.muted))),
              TextButton.icon(
                onPressed: _accountBusy ? null : () => _refreshAccount(state),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (usage.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text('No usage data loaded yet. Tap Refresh to fetch usage stats.', style: TextStyle(fontSize: 12.8, color: c.muted)),
            )
          else ...[
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _usageTile(c, 'Messages today', _fmtNum(messagesToday), Icons.today_outlined),
                _usageTile(c, 'Messages total', _fmtNum(messagesTotal), Icons.forum_outlined),
                _usageTile(c, 'Input tokens', _fmtNum(inputTokens), Icons.login_rounded),
                _usageTile(c, 'Output tokens', _fmtNum(outputTokens), Icons.logout_rounded),
                _usageTile(c, 'Total tokens', _fmtNum(totalTokens), Icons.data_usage_rounded),
                _usageTile(c, 'Conversations', _fmtNum(conversations), Icons.chat_bubble_outline_rounded),
              ],
            ),
            const SizedBox(height: 14),
            _limitBar(c, 'Daily messages', messagesToday, messagesLimit),
            const SizedBox(height: 10),
            _limitBar(c, 'Tokens', totalTokens, tokensLimit),
            if (conversationsLimit != null) ...[
              const SizedBox(height: 10),
              _limitBar(c, 'Conversations', conversations, conversationsLimit),
            ],
          ],
        ]),
      ],
    );
  }

  Widget _usageTile(AppColors c, String label, String value, IconData icon) {
    return Container(
      width: 158,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: c.accent),
              const SizedBox(width: 5),
              Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted))),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text)),
        ],
      ),
    );
  }

  Widget _limitBar(AppColors c, String label, double value, double? limit) {
    if (limit == null || limit <= 0) {
      return Row(
        children: [
          Expanded(child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text))),
          Text('${_fmtNum(value)} · no limit configured', style: TextStyle(fontSize: 11.5, color: c.faint)),
        ],
      );
    }
    final ratio = (value / limit).clamp(0.0, 1.0).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
            const Spacer(),
            Text('${_fmtNum(value)} / ${_fmtNum(limit)}', style: TextStyle(fontSize: 11.5, color: c.muted)),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 7,
            backgroundColor: c.card,
            color: ratio >= 0.9 ? c.danger : c.accent,
          ),
        ),
      ],
    );
  }

  Future<void> _refreshAccount(AppState state) async {
    if (_accountBusy) return;
    setState(() => _accountBusy = true);
    try {
      await Future.wait([state.loadAccount(), state.loadUsage()]);
      if (mounted) showToast(context, 'Account and usage refreshed');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  Future<void> _accountDialog(BuildContext context, AppState state, {required bool edit}) async {
    final raw = state.account;
    final nested = raw['account'] ?? raw['user'] ?? raw['profile'];
    final account = nested is Map ? <String, dynamic>{...raw, ...Map<String, dynamic>.from(nested)} : raw;
    final nameCtl = TextEditingController(text: _firstString(account, ['name', 'display_name', 'full_name'], edit ? state.settings.displayName : ''));
    final emailCtl = TextEditingController(text: _firstString(account, ['email', 'mail'], ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: Text(edit ? 'Edit profile' : 'Sign in'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  edit
                      ? 'Update the local account profile used for greetings, usage statistics, and display.'
                      : 'Sign in to a local profile. Credentials stay on this computer and are never sent to Anthropic.',
                  style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtl, autofocus: !edit, decoration: const InputDecoration(labelText: 'Name', hintText: 'Your name')),
                const SizedBox(height: 12),
                TextField(
                  controller: emailCtl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email', hintText: 'you@example.com', prefixIcon: Icon(Icons.mail_outline_rounded, size: 17)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (nameCtl.text.trim().isEmpty && emailCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Enter a name or email address', error: true);
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(edit ? 'Save profile' : 'Sign in'),
            ),
          ],
        );
      },
    );
    if (ok != true) return;
    if (mounted) setState(() => _accountBusy = true);
    try {
      await state.api.post('/api/account/sign-in', {
        'name': nameCtl.text.trim(),
        'email': emailCtl.text.trim(),
        if (edit) 'update': true,
      });
      await Future.wait([state.loadAccount(), state.loadUsage()]);
      if (mounted && context.mounted) showToast(context, edit ? 'Profile updated' : 'Signed in');
    } catch (e) {
      if (mounted && context.mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  Future<void> _signOut(BuildContext context, AppState state) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You will be signed out of the local profile. Your conversations and settings stay on this computer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok != true) return;
    if (mounted) setState(() => _accountBusy = true);
    try {
      await state.api.post('/api/account/sign-out', {});
      await state.loadAccount();
      await state.loadUsage();
      if (mounted && context.mounted) showToast(context, 'Signed out');
    } catch (e) {
      if (mounted && context.mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Models & thinking
  // ---------------------------------------------------------------------------

  Widget _modelsSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final styleOptions = <(String, String)>[];
    final seen = <String>{};
    void addStyle(String id, String label) {
      if (id.isEmpty || !seen.add(id)) return;
      styleOptions.add((id, label));
    }

    addStyle('normal', 'Normal');
    for (final st in state.styles) {
      addStyle(st.id, st.name);
    }
    if (!seen.contains(s.defaultStyle)) {
      addStyle(s.defaultStyle, s.defaultStyle);
    }
    final selectedStyle = seen.contains(s.defaultStyle) ? s.defaultStyle : 'normal';
    final maxTokensCurrent = (_maxTokensDraft ?? s.maxTokens.toDouble()).clamp(1024.0, 128000.0).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Default model', Icons.memory_rounded, [
          _row(
            c,
            'Default endpoint',
            'Pre-selected for new chats and incognito sessions.',
            SizedBox(
              width: 230,
              child: DropdownButtonFormField<String?>(
                key: ValueKey('ep-${s.defaultEndpointId}'),
                initialValue: state.endpoints.any((e) => e.id == s.defaultEndpointId) ? s.defaultEndpointId : null,
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Automatic (first endpoint)', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13))),
                  ...state.endpoints.map((e) => DropdownMenuItem<String?>(value: e.id, child: Text(e.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                ],
                onChanged: (v) => _patch({'default_endpoint_id': v}),
              ),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Default model',
            'Used when an endpoint has no explicit default.',
            SizedBox(
              width: 230,
              child: DropdownButtonFormField<String?>(
                key: ValueKey('model-${s.defaultModel}-${state.models.length}'),
                initialValue: state.models.any((m) => m.id == s.defaultModel) ? s.defaultModel : null,
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Endpoint default', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13))),
                  ...state.models.map((m) => DropdownMenuItem<String?>(value: m.id, child: Text('${m.name} · ${m.endpointName}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                ],
                onChanged: (v) => _patch({'default_model': v}),
              ),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Default style',
            'Writing style applied to new chats.',
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<String>(
                key: ValueKey('style-$selectedStyle-${state.styles.length}'),
                initialValue: selectedStyle,
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: styleOptions.map((e) => DropdownMenuItem<String>(value: e.$1, child: Text(e.$2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))).toList(),
                onChanged: (v) => _patch({'default_style': v}, toast: 'Default style updated'),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Thinking & effort', Icons.psychology_outlined, [
          _row(c, 'Auto model selection', 'Let Claude choose the best available model for each request.', Switch(value: s.autoModelSelection, onChanged: (v) => _patch({'auto_model_selection': v}, toast: v ? 'Automatic model selection enabled' : 'Automatic model selection disabled'))),
          const _Gap(),
          _row(c, 'Extended thinking by default', 'New chats start with thinking enabled.', Switch(value: s.defaultThinking, onChanged: (v) => _patch({'default_thinking': v}, toast: v ? 'Thinking on by default' : 'Thinking off by default'))),
          const _Gap(),
          _row(
            c,
            'Default effort',
            'How much thinking budget Claude uses when thinking is enabled.',
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String>(
                key: ValueKey('effort-${s.defaultEffort}'),
                initialValue: kEffortLevels.contains(s.defaultEffort) ? s.defaultEffort : 'medium',
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: kEffortLevels.map((e) => DropdownMenuItem<String>(value: e, child: Text(kEffortLabels[e] ?? e, style: const TextStyle(fontSize: 13)))).toList(),
                onChanged: (v) => _patch({'default_effort': v}),
              ),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Max output tokens',
            'Upper bound on response length for new chats (1,024–128,000).',
            SizedBox(
              width: 260,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Slider(
                          value: maxTokensCurrent,
                          min: 1024,
                          max: 128000,
                          divisions: 124,
                          onChanged: (v) => setState(() => _maxTokensDraft = v),
                          onChangeEnd: (v) => _commitMaxTokens(state, ((v / 1024).round() * 1024).clamp(1024, 128000).toInt()),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 76,
                        child: TextField(
                          controller: _maxTokensCtl,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.end,
                          decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                          onSubmitted: (v) {
                            final n = int.tryParse(v.trim());
                            if (n == null) {
                              showToast(context, 'Enter a whole number of tokens', error: true);
                              _maxTokensCtl.text = '${s.maxTokens}';
                              return;
                            }
                            _commitMaxTokens(state, n.clamp(1024, 128000).toInt());
                          },
                        ),
                      ),
                    ],
                  ),
                  Text('${_maxTokensDraft?.round() ?? s.maxTokens} tokens', style: TextStyle(fontSize: 11, color: c.faint)),
                ],
              ),
            ),
          ),
        ]),
      ],
    );
  }

  Future<void> _commitMaxTokens(AppState state, int value) async {
    setState(() {
      _maxTokensDraft = value.toDouble();
      _maxTokensCtl.text = '$value';
    });
    try {
      await state.updateSettings({'max_tokens': value});
      if (mounted) showToast(context, 'Max tokens set to ${_fmtNum(value.toDouble())}');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _maxTokensDraft = null);
    }
  }

  // ---------------------------------------------------------------------------
  // Instructions
  // ---------------------------------------------------------------------------

  Widget _instructionsSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Instructions'),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            'Claude will keep these in mind for this and any of your associated accounts across chats and Cowork within Anthropic’s guidelines. Learn more',
            style: TextStyle(fontSize: 13, color: c.muted, height: 1.45),
          ),
        ),
        Container(
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: TextField(
            controller: _instructionsCtl,
            maxLines: 5,
            minLines: 3,
            onChanged: (_) => setState(() {}),
            style: TextStyle(fontSize: 13.5, color: c.text, height: 1.45),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              hintText: 'e.g. keep explanations brief and to the point',
              hintStyle: TextStyle(fontSize: 13.5, color: c.muted),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('${_instructionsCtl.text.length} chars', style: TextStyle(fontSize: 11.5, color: c.faint)),
            const Spacer(),
            _pillButton(
              context,
              c,
              _saving ? 'Saving…' : 'Save instructions',
              onTap: _saving
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      await _patch({'custom_instructions': _instructionsCtl.text}, toast: 'Instructions saved');
                      if (mounted) setState(() => _saving = false);
                    },
            ),
          ],
        ),
        const SizedBox(height: 22),
        _settingTitle(c, 'Memory'),
        _flatRow(
          c,
          'Generate memory from chats',
          subtitle: 'Allow Claude to generate memory from your chats. Learn more',
          trailing: _toggle(s.memoryEnabled, (v) => _patch({'memory_enabled': v}, toast: v ? 'Memory enabled' : 'Memory disabled')),
        ),
        _flatRow(
          c,
          'Include sensitive topics in memory',
          subtitle: 'Allow Claude to save details about sensitive topics like health conditions or religious beliefs to memory. Learn more',
          trailing: _toggle(_includeSensitiveMemory, (v) => setState(() => _includeSensitiveMemory = v)),
        ),
        _flatRow(
          c,
          'Claude’s memory',
          subtitle: 'View, add to, edit, or delete what’s in memory.',
          trailing: _pillButton(context, c, 'Open', onTap: () => state.setCustomizeTab(5)),
        ),
        _flatRow(
          c,
          'Import memory from other AI providers',
          subtitle: 'Bring relevant context and data from another AI provider to Claude. We’ll provide a prompt you can use to fetch the memory from your other account. Learn more',
          trailing: _pillButton(
            context,
            c,
            'Import',
            onTap: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Import memory'),
                content: const SizedBox(width: 420, child: Text('Copy a prompt that asks your other AI provider to summarize facts about you, then paste the response in Customize → Memories to import it.')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  FilledButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      state.setCustomizeTab(5);
                    },
                    child: const Text('Open memories'),
                  ),
                ],
              ),
            ),
          ),
          divider: false,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tools & memory
  // ---------------------------------------------------------------------------

  Widget _toolsSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _settingTitle(c, 'Capabilities'),
        _flatRow(c, 'Charts and diagrams in chat', trailing: _toggle(_chartsInChat, (v) => setState(() => _chartsInChat = v))),
        _flatRow(
          c,
          'Create and edit files',
          trailing: _toggle(s.codeModeEnabled || _createFiles, (v) {
            setState(() => _createFiles = v);
            _patch({'code_mode_enabled': v});
          }),
        ),
        _flatRow(
          c,
          'Use the internet while making files',
          subtitle: 'Allow Claude to access common package managers to install packages and libraries for data analysis, visualizations, and file processing. View package manager domains. Monitor chats closely as this comes with security risks.',
          trailing: _toggle(s.enableFetchUrl, (v) => _patch({'enable_fetch_url': v}, toast: v ? 'Internet access enabled' : 'Internet access disabled')),
        ),
        const SizedBox(height: 20),
        _settingTitle(c, 'Cloud sandboxes'),
        _flatRow(
          c,
          'Allow API keys and sign-ins from any organization',
          subtitle: 'Malicious code could send data to someone else’s account.',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xFFF6E8C8), borderRadius: BorderRadius.circular(6)),
                child: const Text('Not recommended', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF8A6824))),
              ),
              const SizedBox(width: 6),
              _toggle(_cloudSandbox, (v) => setState(() => _cloudSandbox = v)),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _settingTitle(c, 'Voice'),
        _flatRow(c, 'Microphone', trailing: _select(c, _micSource, const ['Same as system', 'Built-in microphone', 'External microphone'], (v) => setState(() => _micSource = v))),
        _flatRow(c, 'Spoken language', trailing: _select(c, _spokenLanguage, const ['Auto', 'English', 'Spanish', 'French', 'German', 'Hindi'], (v) => setState(() => _spokenLanguage = v))),
        _flatRow(c, 'Dictation language', trailing: _select(c, _dictationLanguage, const ['Auto', 'English', 'Spanish', 'French', 'German', 'Hindi'], (v) => setState(() => _dictationLanguage = v))),
        const SizedBox(height: 20),
        _settingTitle(c, 'Tools & memory'),
        _flatRow(c, 'Memory', subtitle: 'Let Claude save and use memories across chats via the remember tool.', trailing: _toggle(s.memoryEnabled, (v) => _patch({'memory_enabled': v}, toast: v ? 'Memory enabled' : 'Memory disabled'))),
        _flatRow(c, 'Web search', subtitle: 'Allow the web_search tool to look up current information.', trailing: _toggle(s.webSearchEnabled, (v) => _patch({'web_search_enabled': v}, toast: v ? 'Web search enabled' : 'Web search disabled'))),
        _flatRow(c, 'Deep research', subtitle: 'Enable multi-step research mode with extended searching and synthesis.', trailing: _toggle(s.deepResearchEnabled, (v) => _patch({'deep_research_enabled': v}, toast: v ? 'Deep research enabled' : 'Deep research disabled'))),
        _flatRow(c, 'Web fetch tool', subtitle: 'Allow the built-in fetch_url tool to retrieve pages and convert them to text.', trailing: _toggle(s.enableFetchUrl, (v) => _patch({'enable_fetch_url': v}, toast: v ? 'fetch_url enabled' : 'fetch_url disabled'))),
        _flatRow(c, 'Show thinking', subtitle: 'Display extended-thinking blocks in responses.', trailing: _toggle(s.showThinking, (v) => _patch({'show_thinking': v}))),
        _flatRow(c, 'Show tool details', subtitle: 'Display tool calls and results in responses.', trailing: _toggle(s.showToolDetails, (v) => _patch({'show_tool_details': v}))),
        _flatRow(c, 'Computer use', subtitle: 'Let Claude see the screen and control the mouse, keyboard, clipboard and applications through the bundled Computer Use MCP server. Only chats set to Full access can use it; requires Python, Linux X11/XWayland or Windows.', trailing: _toggle(s.computerUseEnabled, (v) => _toggleComputerUse(context, v)), divider: false),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Voice & speech
  // ---------------------------------------------------------------------------

  Widget _voiceSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Voice & speech', Icons.mic_none_rounded, [
          _row(c, 'Voice', 'Enable voice features and speech playback.', Switch(value: s.voiceEnabled, onChanged: (v) => _patch({'voice_enabled': v}, toast: v ? 'Voice enabled' : 'Voice disabled'))),
          const _Gap(),
          _row(c, 'Dictation', 'Allow speech-to-text input in the composer.', Switch(value: s.dictationEnabled, onChanged: (v) => _patch({'dictation_enabled': v}, toast: v ? 'Dictation enabled' : 'Dictation disabled'))),
          const _Gap(),
          _row(c, 'Read aloud', 'Let Claude read responses aloud on request.', Switch(value: s.readAloudEnabled, onChanged: (v) => _patch({'read_aloud_enabled': v}, toast: v ? 'Read aloud enabled' : 'Read aloud disabled'))),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Test voice', Icons.graphic_eq_rounded, [
          Text(
            'Run a quick local check to confirm text-to-speech and microphone capture work on this computer.',
            style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _speakBusy ? null : () => _testSpeak(state),
                icon: _speakBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(Icons.volume_up_outlined, size: 16),
                label: Text(_speakBusy ? 'Speaking…' : 'Test speak'),
              ),
              OutlinedButton.icon(
                onPressed: _listenBusy ? null : () => _testDictation(state),
                icon: _listenBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(Icons.mic_rounded, size: 16),
                label: Text(_listenBusy ? 'Listening…' : 'Test dictation'),
              ),
            ],
          ),
          if (!s.voiceEnabled || !s.dictationEnabled) ...[
            const SizedBox(height: 10),
            Text(
              'Voice or dictation is currently disabled in settings; tests may still call the engine voice endpoints directly.',
              style: TextStyle(fontSize: 11.5, color: c.faint),
            ),
          ],
        ]),
      ],
    );
  }

  Future<void> _testSpeak(AppState state) async {
    if (_speakBusy) return;
    setState(() => _speakBusy = true);
    try {
      final res = await state.speakText('Hello from Claude Desktop');
      if (mounted) await _showJsonDialog(context, 'Speech test result', res);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _speakBusy = false);
    }
  }

  Future<void> _testDictation(AppState state) async {
    if (_listenBusy) return;
    setState(() => _listenBusy = true);
    try {
      final res = await state.listenDictation();
      if (mounted) await _showJsonDialog(context, 'Dictation test result', res);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _listenBusy = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Code & Cowork
  // ---------------------------------------------------------------------------

  Widget _codeSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return _sectionCard(c, 'Code & Cowork', Icons.terminal_rounded, [
      Text(
        'Defaults for Code and Cowork sessions, workspace tools, and the editor.',
        style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4),
      ),
      const SizedBox(height: 12),
      _row(
        c,
        'Default workspace',
        'Folder where new Code and Cowork chats start.',
        SizedBox(
          width: 290,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _workspaceCtl,
                  decoration: InputDecoration(
                    hintText: '/path/to/workspace',
                    prefixIcon: const Icon(Icons.folder_open_rounded, size: 16),
                    suffixIcon: NativeDialogs.isSupported
                        ? IconButton(
                            tooltip: 'Browse folder',
                            icon: const Icon(Icons.folder_open_rounded, size: 16),
                            onPressed: () async {
                              try {
                                final picked = await NativeDialogs.pickFolder(
                                  title: 'Select default workspace',
                                  initialPath: _workspaceCtl.text.trim().isNotEmpty ? _workspaceCtl.text.trim() : null,
                                );
                                if (picked == null || picked.trim().isEmpty) return;
                                if (!context.mounted) return;
                                _workspaceCtl.text = picked.trim();
                                await _saveWorkspace(picked.trim());
                              } on MissingPluginException {
                                if (context.mounted) showToast(context, 'Native folder picker is not available here.', error: true);
                              } catch (e) {
                                if (context.mounted) showToast(context, 'Could not open folder picker: $e', error: true);
                              }
                            },
                          )
                        : null,
                  ),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  onSubmitted: (v) => _saveWorkspace(v),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Save workspace path',
                icon: const Icon(Icons.check_rounded, size: 18),
                onPressed: () => _saveWorkspace(_workspaceCtl.text),
              ),
            ],
          ),
        ),
      ),
      const _Gap(),
      _row(c, 'Code mode', 'Show and enable Code-specific workspace and terminal tools.', Switch(value: s.codeModeEnabled, onChanged: (v) => _patch({'code_mode_enabled': v}, toast: v ? 'Code mode enabled' : 'Code mode disabled'))),
      const _Gap(),
      _row(c, 'Editor word wrap', 'Wrap long lines in the file editor and previews.', Switch(value: s.editorWordWrap, onChanged: (v) => _patch({'editor_word_wrap': v}))),
    ]);
  }

  Future<void> _saveWorkspace(String raw) async {
    await _patch({'default_workspace': raw.trim()}, toast: 'Default workspace saved');
  }

  // ---------------------------------------------------------------------------
  // Desktop app
  // ---------------------------------------------------------------------------

  Widget _desktopSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final channel = const ['stable', 'beta', 'alpha'].contains(s.updateChannel) ? s.updateChannel : 'stable';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Desktop integration', Icons.computer_rounded, [
          _row(c, 'System tray', 'Keep Claude running in the system tray when the window is closed.', Switch(value: s.showTray, onChanged: (v) => _patch({'show_tray': v}))),
          const _Gap(),
          _row(c, 'Notifications', 'Show desktop notifications for completed responses and scheduled tasks.', Switch(value: s.notificationsEnabled, onChanged: (v) => _patch({'notifications_enabled': v}))),
          const _Gap(),
          _row(c, 'Start on login', 'Launch Claude Desktop automatically when you sign in.', Switch(value: s.startupOnLogin, onChanged: (v) => _patch({'startup_on_login': v}, toast: v ? 'Will start on login' : 'Start on login disabled'))),
          const _Gap(),
          _row(c, 'Hardware acceleration', 'Use GPU compositing for smoother rendering. Restart may be required.', Switch(value: s.hardwareAcceleration, onChanged: (v) => _patch({'hardware_acceleration': v}, toast: 'Restart the app to apply hardware acceleration changes'))),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Updates & feedback', Icons.system_update_alt_rounded, [
          _row(c, 'Automatic updates', 'Check for and download updates in the background.', Switch(value: s.autoUpdate, onChanged: (v) => _patch({'auto_update': v}))),
          const _Gap(),
          _row(
            c,
            'Update channel',
            'Choose which release channel receives updates.',
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String>(
                key: ValueKey('channel-$channel'),
                initialValue: channel,
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: const [
                  DropdownMenuItem(value: 'stable', child: Text('Stable', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'beta', child: Text('Beta', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'alpha', child: Text('Alpha', style: TextStyle(fontSize: 13))),
                ],
                onChanged: (v) => _patch({'update_channel': v}, toast: 'Update channel set to $v'),
              ),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Check for updates',
            'Ask the engine whether a newer desktop build is available.',
            OutlinedButton.icon(
              onPressed: _updateBusy ? null : () => _checkUpdates(state),
              icon: _updateBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.refresh_rounded, size: 15),
              label: Text(_updateBusy ? 'Checking…' : 'Check now'),
            ),
          ),
          const _Gap(),
          _row(c, 'Beta features', 'Opt in to experimental features that may change or be removed.', Switch(value: s.betaFeatures, onChanged: (v) => _patch({'beta_features': v}, toast: v ? 'Beta features enabled' : 'Beta features disabled'))),
          const _Gap(),
          _row(c, 'Telemetry', 'Send anonymous crash and usage diagnostics to help improve the app.', Switch(value: s.telemetryEnabled, onChanged: (v) => _patch({'telemetry_enabled': v}, toast: v ? 'Telemetry enabled' : 'Telemetry disabled'))),
        ]),
      ],
    );
  }

  Future<void> _checkUpdates(AppState state) async {
    if (_updateBusy) return;
    setState(() => _updateBusy = true);
    try {
      final res = await state.checkUpdates();
      if (!mounted) return;
      await _showUpdateDialog(state, res);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _updateBusy = false);
    }
  }

  Future<void> _showUpdateDialog(AppState state, Map<String, dynamic> res) async {
    final current = '${res['current'] ?? res['current_version'] ?? state.health['version'] ?? '—'}';
    final latest = '${res['latest'] ?? res['latest_version'] ?? res['version'] ?? current}';
    final available = res['update_available'] is bool ? res['update_available'] as bool : (res['available'] is bool ? res['available'] as bool : latest != current);
    final notesRaw = res['changelog'] ?? res['release_notes'] ?? res['notes'] ?? res['body'] ?? '';
    final notes = notesRaw is String ? notesRaw : (notesRaw == null ? '' : prettyJson(notesRaw));
    final url = '${res['url'] ?? res['html_url'] ?? res['download_url'] ?? ''}';
    final c = AppColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 640),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.system_update_alt_rounded, size: 19, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Updates', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                    Pill(available ? 'Update available' : 'Up to date', color: available ? c.warning : c.success, fontSize: 10.5),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(height: 1, color: c.border),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _infoRow(c, 'Current version', current),
                      _infoRow(c, 'Latest version', latest),
                      _infoRow(c, 'Status', available ? 'A new version is ready to install.' : 'You are running the latest version.'),
                      if (url.isNotEmpty) _infoRow(c, 'Release URL', url),
                      if (notes.trim().isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text('Changelog', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted)),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                          child: SelectableText(notes, style: TextStyle(fontSize: 12.3, color: c.text, height: 1.45)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 9, 10, 9),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: prettyJson(res)));
                        if (ctx.mounted) showToast(ctx, 'Update info copied');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text('Copy details'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Remote control
  // ---------------------------------------------------------------------------

  Widget _remoteSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final data = _remote;
    final enabled = data['enabled'] is bool ? data['enabled'] as bool : (data['pairing_enabled'] is bool ? data['pairing_enabled'] as bool : s.remoteControlEnabled);
    final code = _firstString(data, ['pairing_code', 'pair_code', 'code', 'token'], '');
    final host = _firstString(data, ['host', 'hostname', 'url', 'address', 'base_url'], '');
    final port = data['port'];
    final note = _firstString(data, ['note', 'message', 'instructions', 'detail'], '');
    final statusText = _firstString(data, ['status', 'state'], enabled ? 'Enabled' : 'Disabled');
    final hostDisplay = host.isEmpty ? '' : (port != null && !host.contains(':') && !host.startsWith('http') ? '$host:$port' : host);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(
          c,
          'Remote control',
          Icons.settings_remote_rounded,
          [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Allow pairing with the Claude mobile app or another device on your network.', style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4)),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Pill(enabled ? 'Active' : 'Inactive', color: enabled ? c.success : c.muted, icon: enabled ? Icons.circle : null, fontSize: 10.5),
                          const SizedBox(width: 6),
                          Text(statusText, style: TextStyle(fontSize: 11.5, color: c.faint)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (_remoteLoading || _remoteBusy)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.8)),
                  ),
                Switch(
                  value: enabled,
                  onChanged: _remoteBusy ? null : (v) => _toggleRemote(v),
                ),
              ],
            ),
            if (_remoteError != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.danger.withValues(alpha: 0.3))),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded, size: 15, color: c.danger),
                    const SizedBox(width: 7),
                    Expanded(child: SelectableText('Could not load remote status: $_remoteError', style: TextStyle(fontSize: 12, color: c.danger, height: 1.4))),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text('Pairing code', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                const Spacer(),
                TextButton.icon(
                  onPressed: _remoteLoading ? null : _loadRemote,
                  icon: const Icon(Icons.refresh_rounded, size: 14),
                  label: const Text('Refresh status'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      code.isEmpty ? 'No pairing code available' : code,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: code.isEmpty ? 12.5 : 18,
                        fontWeight: code.isEmpty ? FontWeight.w400 : FontWeight.w700,
                        letterSpacing: code.isEmpty ? 0 : 1.6,
                        color: code.isEmpty ? c.faint : c.text,
                      ),
                    ),
                  ),
                  if (code.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: code));
                        if (context.mounted) showToast(context, 'Pairing code copied');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copy code'),
                    ),
                ],
              ),
            ),
            if (hostDisplay.isNotEmpty) ...[
              const SizedBox(height: 10),
              _infoRow(c, 'Host', hostDisplay),
            ],
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline_rounded, size: 15, color: c.muted),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      note.isNotEmpty
                          ? note
                          : 'Keep the pairing code private. Anyone with the code and network access to this host can send messages through the local engine.',
                      style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Import & export
  // ---------------------------------------------------------------------------

  Widget _transferSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Backup & transfer', Icons.swap_vert_rounded, [
          _row(
            c,
            'Export all data',
            'Download a JSON snapshot of conversations, projects, skills, memories, settings, and plugins.',
            OutlinedButton.icon(
              onPressed: _exportBusy ? null : () => _exportAll(state),
              icon: _exportBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.download_rounded, size: 15),
              label: Text(_exportBusy ? 'Exporting…' : 'Export'),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Import data',
            'Restore a previous export from this or another computer. Choose merge or replace mode.',
            OutlinedButton.icon(
              onPressed: () => _openImportDialog(state),
              icon: const Icon(Icons.upload_file_rounded, size: 15),
              label: const Text('Import JSON'),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Import from another computer',
            'Paste the JSON export from another Claude Desktop installation and merge it into this one.',
            OutlinedButton.icon(
              onPressed: () => _openImportDialog(state, forceMerge: true),
              icon: const Icon(Icons.laptop_rounded, size: 15),
              label: const Text('Merge export'),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Import Claude Code CLI sessions',
            'Import session transcripts from a local Claude Code folder into projects and conversations.',
            OutlinedButton.icon(
              onPressed: _claudeImportBusy ? null : () => _importClaudeCode(state),
              icon: _claudeImportBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.terminal_rounded, size: 15),
              label: Text(_claudeImportBusy ? 'Importing…' : 'Import sessions'),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _sectionCard(c, 'Configuration templates', Icons.description_outlined, [
          Text(
            'Generate a configuration template for device management or to share defaults with a team.',
            style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4),
          ),
          const SizedBox(height: 12),
          _row(
            c,
            'Template format',
            'JSON policy, Windows ADMX/ADML, or macOS plist.',
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String>(
                key: ValueKey('template-$_templateFormat'),
                initialValue: _templateFormat,
                isExpanded: true,
                decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9)),
                items: const [
                  DropdownMenuItem(value: 'json', child: Text('JSON', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'admx', child: Text('ADMX / ADML', style: TextStyle(fontSize: 13))),
                  DropdownMenuItem(value: 'plist', child: Text('macOS plist', style: TextStyle(fontSize: 13))),
                ],
                onChanged: (v) => setState(() => _templateFormat = v ?? 'json'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => _exportTemplateDialog(state),
              icon: const Icon(Icons.file_download_outlined, size: 16),
              label: const Text('Export template'),
            ),
          ),
        ]),
      ],
    );
  }

  Future<void> _exportAll(AppState state) async {
    if (_exportBusy) return;
    setState(() => _exportBusy = true);
    try {
      final data = await state.exportData();
      if (mounted) await _showJsonDialog(context, 'Exported data', data);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  Future<void> _openImportDialog(AppState state, {bool forceMerge = false}) async {
    final ctl = TextEditingController();
    var mode = 'merge';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final c = AppColors.of(ctx);
          return AlertDialog(
            title: Text(forceMerge ? 'Import from another computer' : 'Import data'),
            content: SizedBox(
              width: 580,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    forceMerge
                        ? 'Paste the export JSON from another computer. Records are merged with existing data on this machine.'
                        : 'Paste an export JSON snapshot below. Choose whether to merge it with existing data or replace current data.',
                    style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                  ),
                  if (!forceMerge) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        _modeChip(ctx, c, 'Merge', mode == 'merge', () => setLocal(() => mode = 'merge')),
                        _modeChip(ctx, c, 'Replace', mode == 'replace', () => setLocal(() => mode = 'replace')),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: ctl,
                    maxLines: 12,
                    minLines: 6,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(hintText: '{\n  "conversations": [],\n  "settings": {}\n}'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final raw = ctl.text.trim();
                  if (raw.isEmpty) {
                    showToast(ctx, 'Paste exported JSON first', error: true);
                    return;
                  }
                  dynamic decoded;
                  try {
                    decoded = jsonDecode(raw);
                  } catch (e) {
                    showToast(ctx, 'Invalid JSON: $e', error: true);
                    return;
                  }
                  if (decoded is! Map) {
                    showToast(ctx, 'Export JSON must be an object', error: true);
                    return;
                  }
                  Navigator.pop(ctx, {'data': decoded, 'mode': forceMerge ? 'merge' : mode});
                },
                child: Text(forceMerge ? 'Import and merge' : 'Import'),
              ),
            ],
          );
        },
      ),
    );
    if (result == null) return;
    try {
      final res = await state.importData(result['data'], mode: '${result['mode']}');
      if (mounted) {
        final counts = res['imported'] ?? res['summary'] ?? res['counts'];
        showToast(context, counts == null ? 'Data imported' : 'Data imported: ${counts is String ? counts : prettyJson(counts)}');
      }
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  Widget _modeChip(BuildContext context, AppColors c, String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.card,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: selected ? c.accent : c.border),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, color: selected ? c.accent : c.muted, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Future<void> _importClaudeCode(AppState state) async {
    final pathCtl = TextEditingController();
    final path = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: const Text('Import Claude Code CLI sessions'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter the path to your Claude Code projects directory (usually ~/.claude/projects) or a specific session file. Imported sessions appear as projects and conversations.',
                  style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pathCtl,
                  autofocus: true,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                  decoration: const InputDecoration(labelText: 'Claude Code sessions path', hintText: '~/.claude/projects', prefixIcon: Icon(Icons.folder_open_rounded, size: 17)),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (pathCtl.text.trim().isEmpty) {
                  showToast(ctx, 'Enter a folder or file path', error: true);
                  return;
                }
                Navigator.pop(ctx, pathCtl.text.trim());
              },
              child: const Text('Import sessions'),
            ),
          ],
        );
      },
    );
    if (path == null) return;
    setState(() => _claudeImportBusy = true);
    try {
      final res = await state.api.post('/api/import/claude-code', {'path': path});
      try {
        await state.loadConversations();
        await state.loadProjects();
      } catch (_) {}
      if (!mounted) return;
      await _showJsonDialog(
        context,
        'Claude Code import',
        res is Map ? Map<String, dynamic>.from(res) : {'result': res},
      );
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _claudeImportBusy = false);
    }
  }

  Future<void> _exportTemplateDialog(AppState state) async {
    try {
      final res = await state.exportTemplate(_templateFormat);
      String content;
      final raw = res['content'] ?? res['template'] ?? res['data'];
      if (raw is String) {
        content = raw;
      } else if (raw != null) {
        content = (raw is Map || raw is List) ? prettyJson(raw) : '$raw';
      } else {
        content = prettyJson(res);
      }
      if (mounted) await _showJsonDialog(context, 'Configuration template (${_templateFormat.toUpperCase()})', content);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Enterprise
  // ---------------------------------------------------------------------------

  Widget _enterpriseSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    final policy = _policy;
    final managed = policy['managed'] == true || policy['is_managed'] == true;
    final org = _firstString(policy, ['organization', 'org', 'organization_name', 'tenant'], '');
    final entries = _policyEntries(policy);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(
          c,
          'Enterprise policy',
          Icons.business_rounded,
          [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 7,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Pill(managed ? 'Managed device' : 'Not managed', color: managed ? c.accent : c.muted, icon: managed ? Icons.verified_user_outlined : Icons.shield_outlined, fontSize: 10.5),
                      if (org.isNotEmpty) Text(org, style: TextStyle(fontSize: 12.5, color: c.muted)),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _policyLoading ? null : _loadPolicy,
                  icon: _policyLoading
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8))
                      : const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!managed)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 15, color: c.muted),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'This device is not managed by an organization. No enterprise policies are enforced; defaults come from your local settings.',
                        style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            if (_policyError != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.danger.withValues(alpha: 0.3))),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.error_outline_rounded, size: 15, color: c.danger),
                    const SizedBox(width: 7),
                    Expanded(child: SelectableText('Could not load enterprise policy: $_policyError', style: TextStyle(fontSize: 12, color: c.danger, height: 1.4))),
                  ],
                ),
              ),
            ],
            if (_policyLoading && policy.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.8)),
                ),
              )
            else if (entries.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Policy summary', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted)),
              const SizedBox(height: 4),
              ...entries.take(14).map((e) => _infoRow(c, e.$1, e.$2)),
              if (entries.length > 14)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('…and ${entries.length - 14} more fields. View the full policy JSON for details.', style: TextStyle(fontSize: 11.5, color: c.faint)),
                ),
            ] else if (!_policyLoading) ...[
              const SizedBox(height: 10),
              Text(
                'Policy schema: managed, organization, allowed_endpoints, disabled_features, telemetry, update_channel, default_workspace.',
                style: TextStyle(fontSize: 11.8, color: c.faint, height: 1.4),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: policy.isEmpty ? null : () => _showJsonDialog(context, 'Enterprise policy', policy),
                  icon: const Icon(Icons.description_outlined, size: 15),
                  label: const Text('View policy JSON'),
                ),
                FilledButton.icon(
                  onPressed: () => _exportTemplateDialog(state),
                  icon: const Icon(Icons.file_download_outlined, size: 16),
                  label: const Text('Export template'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  List<(String, String)> _policyEntries(Map<String, dynamic> policy) {
    if (policy.isEmpty) return const [];
    final out = <(String, String)>[];
    final nested = policy['policy'] ?? policy['policies'] ?? policy['settings'];
    final source = nested is Map ? Map<String, dynamic>.from(nested) : policy;
    for (final e in source.entries) {
      if (e.key == 'policy' || e.key == 'policies' || e.key == 'settings' || e.key == 'schema') continue;
      final v = e.value;
      if (v == null) {
        out.add((e.key, '—'));
      } else if (v is Map || v is List) {
        out.add((e.key, prettyJson(v)));
      } else {
        out.add((e.key, '$v'));
      }
    }
    final schema = source['schema'] ?? policy['schema'];
    if (out.isEmpty && schema is Map) {
      for (final k in schema.keys) {
        out.add(('$k', 'supported'));
      }
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Diagnostics & maintenance
  // ---------------------------------------------------------------------------

  Widget _diagnosticsSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'Diagnostics & maintenance', Icons.build_outlined, [
          _row(
            c,
            'Run diagnostics',
            'Collect app version, OS, data directory, database size, record counts, and recent logs.',
            OutlinedButton.icon(
              onPressed: _diagBusy ? null : () => _runDiagnostics(state),
              icon: _diagBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.troubleshoot_rounded, size: 15),
              label: Text(_diagBusy ? 'Running…' : 'Run diagnostics'),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Clear cache',
            'Remove cached models, thumbnails, and temporary files. Conversations are not affected.',
            OutlinedButton.icon(
              onPressed: _cacheBusy ? null : () => _clearCache(state),
              icon: _cacheBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.cleaning_services_outlined, size: 15),
              label: const Text('Clear cache'),
            ),
          ),
          const _Gap(),
          _row(
            c,
            'Reset app data',
            'Delete conversations, projects, settings, skills, memories, and plugins, keeping your local account profile.',
            OutlinedButton.icon(
              onPressed: _resetBusy ? null : () => _resetAppData(state),
              icon: _resetBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                  : const Icon(Icons.delete_forever_outlined, size: 15),
              label: const Text('Reset app data'),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _engineInfoCard(c, state),
      ],
    );
  }

  Future<void> _runDiagnostics(AppState state) async {
    if (_diagBusy) return;
    setState(() => _diagBusy = true);
    try {
      final diag = await state.getDiagnostics();
      if (mounted) await _showDiagnosticsDialog(diag);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _diagBusy = false);
    }
  }

  Future<void> _showDiagnosticsDialog(Map<String, dynamic> diag) async {
    final c = AppColors.of(context);
    final pairs = <(String, String)>[];
    void add(String label, List<String> keys) {
      for (final k in keys) {
        if (diag.containsKey(k) && diag[k] != null) {
          final v = diag[k];
          pairs.add((label, v is String ? v : prettyJson(v)));
          return;
        }
      }
    }

    add('Version', ['version', 'app_version']);
    add('OS', ['os', 'platform', 'system']);
    add('Data directory', ['data_dir', 'data_directory']);
    add('Database size', ['db_size', 'database_size', 'db_size_bytes', 'database_bytes', 'storage_size']);
    add('Counts', ['counts', 'stats', 'records', 'tables']);
    add('Logs', ['logs', 'recent_logs', 'log', 'log_tail']);
    final fullJson = prettyJson(diag);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740, maxHeight: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.troubleshoot_rounded, size: 19, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Diagnostics', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(height: 1, color: c.border),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...pairs.map((e) => _infoRow(c, e.$1, e.$2)),
                      if (pairs.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text('Full report', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted)),
                        const SizedBox(height: 5),
                      ],
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                        child: SelectableText(fullJson, style: TextStyle(fontFamily: 'monospace', fontSize: 11.8, height: 1.45, color: c.text)),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 9, 10, 9),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: fullJson));
                        if (ctx.mounted) showToast(ctx, 'Diagnostics copied');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text('Copy report'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clearCache(AppState state) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear cache?'),
        content: const Text('Cached models, thumbnails, and temporary files will be removed. Your conversations and settings are not affected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear cache')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _cacheBusy = true);
    try {
      await state.clearCache();
      if (mounted) showToast(context, 'Cache cleared');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _cacheBusy = false);
    }
  }

  Future<void> _resetAppData(AppState state) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final c = AppColors.of(ctx);
          return AlertDialog(
            title: const Text('Reset app data?'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This permanently deletes conversations, projects, settings, skills, memories, and installed plugins. Your local account profile is kept.',
                    style: TextStyle(fontSize: 13, color: c.muted, height: 1.45),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctl,
                    autofocus: true,
                    onChanged: (_) => setLocal(() {}),
                    decoration: const InputDecoration(labelText: 'Type RESET to confirm', hintText: 'RESET'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: c.danger),
                onPressed: ctl.text.trim() == 'RESET' ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Reset everything'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    setState(() => _resetBusy = true);
    try {
      await state.resetAppData(keepAccount: true);
      if (mounted) {
        setState(() => _syncControllers(state));
        showToast(context, 'App data reset');
      }
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _resetBusy = false);
    }
  }

  // ---------------------------------------------------------------------------
  // About
  // ---------------------------------------------------------------------------

  Widget _aboutSection(BuildContext context, AppState state, AppColors c, AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(c, 'About Claude Desktop', Icons.info_outline_rounded, [
          _infoRow(c, 'Application', 'Claude Desktop Clone'),
          _infoRow(c, 'App version', '1.0.0'),
          _infoRow(c, 'Engine version', state.health['version'] ?? '—'),
          _infoRow(c, 'Platform', 'Flutter desktop · Windows / Linux / Android'),
          const SizedBox(height: 10),
          Text('Links', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _link(c, 'Claude', 'https://claude.ai'),
              _link(c, 'Anthropic', 'https://www.anthropic.com'),
              _link(c, 'Documentation', 'https://docs.anthropic.com'),
              _link(c, 'Support', 'https://support.anthropic.com'),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _updateBusy ? null : () => _checkUpdates(state),
                icon: _updateBusy
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Icon(Icons.system_update_alt_rounded, size: 16),
                label: Text(_updateBusy ? 'Checking…' : 'Check for updates'),
              ),
              OutlinedButton.icon(
                onPressed: () => _showJsonDialog(context, 'About', {
                  'app': 'Claude Desktop Clone',
                  'app_version': '1.0.0',
                  'engine_version': state.health['version'] ?? '—',
                  'api_base_url': state.api.baseUrl,
                  'data_dir': state.health['data_dir'] ?? '—',
                }),
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('Copy version info'),
              ),
            ],
          ),
        ]),
        const SizedBox(height: 14),
        _engineInfoCard(c, state),
      ],
    );
  }

  Widget _link(AppColors c, String label, String url) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.link_rounded, size: 14, color: c.accent),
        const SizedBox(width: 4),
        Tooltip(
          message: url,
          child: SelectableText(
            label,
            style: TextStyle(fontSize: 12.8, color: c.accent, fontWeight: FontWeight.w600, decoration: TextDecoration.underline, decorationColor: c.accent),
          ),
        ),
      ],
    );
  }

  Widget _engineInfoCard(AppColors c, AppState state) {
    return _sectionCard(c, 'Engine', Icons.dns_outlined, [
      _infoRow(c, 'Status', state.booted ? 'Connected' : 'Offline', color: state.booted ? c.success : c.danger),
      _infoRow(c, 'Version', state.health['version'] ?? '—'),
      _infoRow(c, 'API base URL', state.api.baseUrl),
      _infoRow(c, 'Data directory', '${state.health['data_dir'] ?? '—'}'),
      _infoRow(c, 'Providers', (state.health['providers'] as List?)?.join(', ') ?? 'anthropic, openai'),
      const SizedBox(height: 8),
      Text(
        'The engine stores data in SQLite (WAL mode) and serves this UI plus the REST/SSE/WebSocket API. Incognito chats stay in memory and are never written to disk.',
        style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.45),
      ),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Shared dialogs & helpers
  // ---------------------------------------------------------------------------

  Future<void> _showJsonDialog(BuildContext context, String title, dynamic data) async {
    final text = data is String ? data : prettyJson(data);
    final c = AppColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.description_outlined, size: 19, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(height: 1, color: c.border),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: SelectableText(
                      text,
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.45, color: c.text),
                    ),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 9, 10, 9),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (ctx.mounted) showToast(ctx, 'Copied to clipboard');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 14),
                      label: const Text('Copy'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // UI primitives
  // ---------------------------------------------------------------------------

  Widget _themeSwitch(BuildContext context, AppColors c, String value) {
    final options = [('light', 'Light', Icons.light_mode_outlined), ('dark', 'Dark', Icons.dark_mode_outlined), ('system', 'System', Icons.brightness_auto_outlined)];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: options.map((o) {
          final sel = value == o.$1;
          return InkWell(
            onTap: () => _patch({'theme': o.$1}),
            borderRadius: BorderRadius.circular(7),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(color: sel ? c.surface : Colors.transparent, borderRadius: BorderRadius.circular(7), boxShadow: sel ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08), blurRadius: 3, offset: const Offset(0, 1))] : null),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(o.$3, size: 14, color: sel ? c.accent : c.muted),
                  const SizedBox(width: 4),
                  Text(o.$2, style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: sel ? c.text : c.muted)),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _sectionCard(AppColors c, String title, IconData icon, List<Widget> children, {List<Widget> actions = const []}) {
    return CardBox(
      padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text))),
              ...actions,
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _row(AppColors c, String title, String subtitle, Widget trailing) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600, color: c.text)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 12.3, color: c.muted, height: 1.4)),
            ],
          ),
        ),
        const SizedBox(width: 14),
        trailing,
      ],
    );
  }

  Widget _infoRow(AppColors c, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 130, child: Text(label, style: TextStyle(fontSize: 12.8, color: c.muted))),
          Expanded(child: SelectableText(value, style: TextStyle(fontFamily: 'monospace', fontSize: 12.3, color: color ?? c.text, height: 1.4))),
        ],
      ),
    );
  }
}

class _SettingsPluginsPanel extends StatefulWidget {
  final AppState state;

  const _SettingsPluginsPanel({required this.state});

  @override
  State<_SettingsPluginsPanel> createState() => _SettingsPluginsPanelState();
}

class _SettingsPluginsPanelState extends State<_SettingsPluginsPanel> {
  final TextEditingController _searchCtl = TextEditingController();
  String _tab = 'All';
  final Set<String> _busy = {};

  AppState get state => widget.state;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final query = _searchCtl.text.trim().toLowerCase();
    final bundled = (state.pluginDirectory['bundled'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final installed = state.plugins.where((p) => p.installed || p.enabled).toList();
    List<Map<String, dynamic>> active;
    if (installed.isNotEmpty) {
      active = installed
          .map((p) => <String, dynamic>{
                'id': p.id,
                'name': p.name,
                'description': p.description,
                'author': p.author.isEmpty ? 'Anthropic' : p.author,
                'category': p.category,
                '_installed': true,
              })
          .toList();
    } else {
      active = bundled.take(4).toList();
    }
    final activeIds = active.map((e) => '${e['id']}').toSet();
    var notActive = bundled.where((e) => !activeIds.contains('${e['id']}')).toList();
    if (notActive.isEmpty) {
      notActive = [
        {'id': 'gmail', 'name': 'Gmail', 'description': 'Draft, search, and organize your email', 'author': 'Google', 'category': 'connector', '_catalog': true},
        {'id': 'google-calendar', 'name': 'Google Calendar', 'description': 'Read and schedule events across your calendars', 'author': 'Google', 'category': 'connector', '_catalog': true},
        {'id': 'google-drive', 'name': 'Google Drive', 'description': 'Search and read files from your Drive', 'author': 'Google', 'category': 'connector', '_catalog': true},
      ];
    }
    bool matches(Map<String, dynamic> p) {
      final cat = '${p['category'] ?? ''}'.toLowerCase();
      if (_tab == 'Connectors' && !(cat.contains('connector') || cat.contains('extension'))) return false;
      if (_tab == 'Skills' && !cat.contains('skill')) return false;
      if (query.isEmpty) return true;
      return '${p['name'] ?? ''} ${p['description'] ?? ''}'.toLowerCase().contains(query);
    }

    final activeList = active.where(matches).toList();
    final inactiveList = notActive.where(matches).toList();

    Widget row(Map<String, dynamic> p, {required bool isActive}) {
      final name = '${p['name'] ?? p['id']}';
      final cat = '${p['category'] ?? 'skill'}';
      final kind = cat.contains('connector') || cat.contains('extension') ? 'Connector' : (cat == 'tool' ? 'Tool' : 'Skill');
      final author = '${p['author'] ?? 'Anthropic'}';
      final id = '${p['id']}';
      final busy = _busy.contains(id);
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.55)))),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border.withValues(alpha: 0.6))),
              alignment: Alignment.center,
              child: Icon(kind == 'Skill' ? Icons.bolt_rounded : Icons.extension_outlined, size: 16, color: c.muted),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text))),
                      const SizedBox(width: 4),
                      Icon(Icons.verified_outlined, size: 14, color: c.muted),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text('$kind · By $author', style: TextStyle(fontSize: 11.5, color: c.muted)),
                ],
              ),
            ),
            if (!isActive)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : HoverBuilder(
                        onTap: () => _connect(p),
                        builder: (context, hovering) => Container(
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(color: hovering ? c.cardHover : c.card, borderRadius: BorderRadius.circular(8)),
                          alignment: Alignment.center,
                          child: Text('Connect', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.text)),
                        ),
                      ),
              ),
            PopupMenuButton<String>(
              tooltip: 'Plugin options',
              padding: EdgeInsets.zero,
              icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
              onSelected: (v) async {
                if (v == 'toggle') {
                  if (p['_installed'] == true) {
                    try {
                      await state.togglePlugin(id);
                    } catch (e) {
                      if (context.mounted) showToast(context, '$e', error: true);
                    }
                  } else {
                    await _connect(p);
                  }
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(value: 'toggle', height: 34, child: Text(isActive ? 'Disable' : 'Connect')),
              ],
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 34,
                child: TextField(
                  controller: _searchCtl,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: 13, color: c.text),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: c.card,
                    hintText: 'Filter your plugins',
                    hintStyle: TextStyle(fontSize: 13, color: c.muted),
                    prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.muted),
                    prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final t in const ['All', 'Connectors', 'Skills'])
                    InkWell(
                      onTap: () => setState(() => _tab = t),
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                        decoration: BoxDecoration(color: _tab == t ? c.surface : Colors.transparent, borderRadius: BorderRadius.circular(7)),
                        child: Text(t, style: TextStyle(fontSize: 12.5, fontWeight: _tab == t ? FontWeight.w600 : FontWeight.w500, color: _tab == t ? c.text : c.muted)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.filter_list_rounded, size: 18, color: c.muted),
          ],
        ),
        const SizedBox(height: 18),
        if (query.isEmpty) ...[
          Text('Active', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
          const SizedBox(height: 12),
          if (installed.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('Included', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.muted))),
        ],
        for (final p in activeList) row(p, isActive: true),
        if (query.isNotEmpty && activeList.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('No active plugins match "$query".', style: TextStyle(fontSize: 12.5, color: c.muted))),
        if (inactiveList.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(query.isEmpty ? 'Not active' : 'Results', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
          const SizedBox(height: 8),
          for (final p in inactiveList) row(p, isActive: false),
        ],
      ],
    );
  }

  Future<void> _connect(Map<String, dynamic> p) async {
    final id = '${p['id']}';
    if (p['_catalog'] == true) {
      if (mounted) showToast(context, '${p['name']} uses OAuth in the official app. Add a custom MCP connector under Customize → Connectors.');
      return;
    }
    setState(() => _busy.add(id));
    try {
      await state.installPlugin(id: id);
      if (mounted) showToast(context, 'Installed ${p['name'] ?? id}');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }
}

class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) {
    return Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Divider(color: AppColors.of(context).border, height: 1));
  }
}

// -----------------------------------------------------------------------------
// Small data helpers (tolerant of engine payload variations)
// -----------------------------------------------------------------------------

String _firstString(Map<String, dynamic> m, List<String> keys, [String fallback = '']) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
  }
  return fallback;
}

double _numFrom(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v.toDouble();
    if (v is String) {
      final parsed = double.tryParse(v);
      if (parsed != null) return parsed;
    }
  }
  return 0;
}

String _fmtNum(double n) {
  final rounded = n.round();
  if (rounded == n) {
    final s = rounded.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }
  return n.toStringAsFixed(1);
}
