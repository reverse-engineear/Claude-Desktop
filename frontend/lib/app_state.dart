// ignore_for_file: use_null_aware_elements
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'api.dart';
import 'models.dart';

class AppState extends ChangeNotifier {
  final ApiClient api;
  AppState(this.api);

  bool booting = true;
  bool booted = false;
  String? bootError;
  Map<String, dynamic> health = {};

  AppSettings settings = AppSettings();
  List<EndpointView> endpoints = [];
  List<ModelInfo> models = [];
  List<Project> projects = [];
  List<Conversation> conversations = [];
  String conversationSearch = '';
  Timer? _searchDebounce;
  int _conversationsRequestId = 0;
  List<Skill> skills = [];
  List<McpServer> mcpServers = [];
  List<Memory> memories = [];
  List<Artifact> artifacts = [];
  List<PluginInfo> plugins = [];
  List<StyleItem> styles = [];
  List<ScheduledTask> scheduledTasks = [];
  List<SavedArtifact> savedArtifacts = [];
  List<AppNotification> notifications = [];
  Map<String, dynamic> account = {};
  Map<String, dynamic> usage = {};
  Map<String, dynamic> pluginDirectory = {};
  Map<String, List<ProjectFile>> projectFiles = {};
  Map<String, dynamic>? pendingApproval;
  bool webSearchEnabled = true;
  bool deepResearchEnabled = false;
  bool sidebarVisible = true;
  bool quickEntryOpen = false;
  bool commandPaletteOpen = false;
  bool sideChatOpen = false;
  String? selectedStyleId;
  int customizeTab = 0;

  // Navigation
  String section = 'chat';
  String sessionMode = 'chat';
  Conversation? activeConversation;
  List<Message> messages = [];
  String? activeProjectId;
  bool loadingConversation = false;
  bool sidebarOpen = true;
  bool workspacePanelOpen = false;
  bool coworkPanelOpen = false;
  int workspaceTab = 0;

  // Official Claude UI state
  bool chatsCollapsed = false;
  String chatListFilter = 'all'; // all | chats | tasks | scheduled
  String chatListSort = 'last_activity'; // last_activity | alphabetical
  bool chatPanelOpen = false;
  String chatPanelKind = ''; // '' | docs | sheets | slides | whiteboard | design
  String chatPanelTitle = 'Untitled';
  String chatPanelBody = '';
  int homeMood = 0; // 0 waves, 1 snow, 2 plain
  int greetingIndex = 0;
  bool planPillDismissed = false;
  bool _sidebarWasVisible = true;
  String? settingsInitialTab;

  // Composer / chat options
  String selectedEndpointId = '';
  String selectedModel = '';
  String effort = 'medium';
  bool thinking = false;
  String workspacePath = '';
  String permissionMode = 'ask';
  List<String> selectedSkillIds = [];
  List<AttachmentDraft> attachments = [];

  // Chat runtime
  bool sending = false;
  String? chatError;
  String? statusNotice;
  bool incognitoDraft = false;
  bool pendingCancel = false;
  bool _cancelRequested = false;
  bool get cancelRequested => _cancelRequested;
  int _runToken = 0;
  final LiveState live = LiveState();

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Getters
  // -------------------------------------------------------------------------

  String get modeLabel => switch (sessionMode) { 'code' => 'Code', 'cowork' => 'Cowork', _ => 'Chat' };
  bool get isIncognito => activeConversation?.incognito ?? incognitoDraft;
  EndpointView? get selectedEndpoint => endpoints.where((e) => e.id == selectedEndpointId).firstOrNull;
  ModelInfo? get selectedModelInfo =>
      models.where((m) => m.endpointId == selectedEndpointId && m.id == selectedModel).firstOrNull ??
      models.where((m) => m.id == selectedModel).firstOrNull;
  List<ModelInfo> get modelsForSelectedEndpoint => models.where((m) => m.endpointId == selectedEndpointId).toList();
  List<Conversation> get visibleConversations =>
      conversations.where((c) => !c.incognito && c.mode == sessionMode).toList();
  Project? projectById(String? id) {
    if (id == null) return null;
    return projects.where((p) => p.id == id).firstOrNull;
  }

  List<Conversation> conversationsForProject(String projectId) =>
      conversations.where((c) => !c.incognito && c.projectId == projectId).toList();

  List<Skill> get enabledSkills => skills.where((s) => s.enabled).toList();

  List<String> get selectedSkillNames {
    return skills.where((s) => selectedSkillIds.contains(s.id) || selectedSkillIds.contains(s.name)).map((s) => s.name).toList();
  }

  int get connectedMcpCount => mcpServers.where((s) => s.enabled && s.status == 'connected').length;
  int get totalMcpTools => mcpServers.where((s) => s.enabled).fold(0, (n, s) => n + s.tools.length);

  // -------------------------------------------------------------------------
  // Bootstrap & loaders
  // -------------------------------------------------------------------------

  Future<void> bootstrap() async {
    booting = true;
    bootError = null;
    notifyListeners();
    try {
      health = await api.health();
    } catch (e) {
      bootError = '$e';
      booting = false;
      booted = false;
      notifyListeners();
      return;
    }
    await Future.wait([
      _safe(loadSettings),
      _safe(loadEndpoints),
      _safe(loadModels),
      _safe(loadProjects),
      _safe(loadConversations),
      _safe(loadSkills),
      _safe(loadMcp),
      _safe(loadArtifacts),
      _safe(loadMemories),
      _safe(loadPlugins),
      _safe(loadStyles),
      _safe(loadScheduledTasks),
      _safe(loadSavedArtifacts),
      _safe(loadNotifications),
      _safe(loadAccount),
      _safe(loadUsage),
    ]);
    _ensureSelection();
    effort = settings.defaultEffort;
    thinking = settings.defaultThinking;
    webSearchEnabled = settings.webSearchEnabled;
    deepResearchEnabled = settings.deepResearchEnabled;
    sidebarVisible = settings.sidebarVisible;
    booted = true;
    booting = false;
    notifyListeners();
  }

  Future<void> _safe(Future<void> Function() fn) async {
    try {
      await fn();
    } catch (_) {
      // Individual loaders tolerate partial engine failures.
    }
  }

  Future<void> reloadAll() async {
    await Future.wait([
      _safe(loadSettings),
      _safe(loadEndpoints),
      _safe(loadModels),
      _safe(loadProjects),
      _safe(loadConversations),
      _safe(loadSkills),
      _safe(loadMcp),
      _safe(loadArtifacts),
      _safe(loadMemories),
      _safe(loadPlugins),
      _safe(loadStyles),
      _safe(loadScheduledTasks),
      _safe(loadSavedArtifacts),
      _safe(loadNotifications),
      _safe(loadAccount),
      _safe(loadUsage),
    ]);
    _ensureSelection();
    notifyListeners();
  }

  Future<void> loadPlugins() async {
    final j = await api.get('/api/plugins');
    plugins = (j as List).whereType<Map>().map((e) => PluginInfo.fromJson(Map<String, dynamic>.from(e))).toList();
    final d = await api.get('/api/plugins/directory');
    if (d is Map) pluginDirectory = Map<String, dynamic>.from(d);
    notifyListeners();
  }

  Future<void> loadStyles() async {
    final j = await api.get('/api/styles');
    styles = (j as List).whereType<Map>().map((e) => StyleItem.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadScheduledTasks() async {
    final j = await api.get('/api/scheduled-tasks');
    scheduledTasks = (j as List).whereType<Map>().map((e) => ScheduledTask.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadSavedArtifacts() async {
    final j = await api.get('/api/saved-artifacts');
    savedArtifacts = (j as List).whereType<Map>().map((e) => SavedArtifact.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadNotifications() async {
    final j = await api.get('/api/notifications');
    notifications = (j as List).whereType<Map>().map((e) => AppNotification.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadAccount() async {
    final j = await api.get('/api/account');
    if (j is Map) account = Map<String, dynamic>.from(j);
    notifyListeners();
  }

  Future<void> loadUsage() async {
    final j = await api.get('/api/usage');
    if (j is Map) usage = Map<String, dynamic>.from(j);
    notifyListeners();
  }

  Future<void> loadProjectFiles(String projectId) async {
    final j = await api.get('/api/projects/$projectId/files');
    projectFiles[projectId] = (j as List).whereType<Map>().map((e) => ProjectFile.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadSettings() async {
    final j = await api.get('/api/settings');
    if (j is Map) settings = AppSettings.fromJson(Map<String, dynamic>.from(j));
    notifyListeners();
  }

  Future<void> loadEndpoints() async {
    final j = await api.get('/api/endpoints');
    endpoints = (j as List).whereType<Map>().map((e) => EndpointView.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadModels() async {
    final j = await api.get('/api/models');
    models = (j as List).whereType<Map>().map((e) => ModelInfo.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadProjects() async {
    final j = await api.get('/api/projects');
    projects = (j as List).whereType<Map>().map((e) => Project.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadConversations() async {
    final requestId = ++_conversationsRequestId;
    final q = conversationSearch.trim();
    final j = await api.get('/api/conversations', query: q.isEmpty ? null : {'q': q});
    if (requestId != _conversationsRequestId) return;
    conversations = (j as List).whereType<Map>().map((e) => Conversation.fromJson(Map<String, dynamic>.from(e))).toList();
    if (activeConversation != null && !activeConversation!.incognito) {
      final updated = conversations.where((c) => c.id == activeConversation!.id).firstOrNull;
      if (updated != null) activeConversation = updated;
    }
    notifyListeners();
  }

  Future<void> refreshConversations() => _safe(loadConversations);

  void setConversationSearch(String q) {
    if (conversationSearch == q) return;
    conversationSearch = q;
    notifyListeners();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(_safe(loadConversations));
    });
  }

  void clearConversationSearch() {
    _searchDebounce?.cancel();
    final changed = conversationSearch.isNotEmpty;
    conversationSearch = '';
    if (changed) notifyListeners();
    unawaited(_safe(loadConversations));
  }

  Future<void> loadSkills() async {
    final j = await api.get('/api/skills');
    skills = (j as List).whereType<Map>().map((e) => Skill.fromJson(Map<String, dynamic>.from(e))).toList();
    selectedSkillIds = selectedSkillIds.where((id) => skills.any((s) => s.id == id && s.enabled)).toList();
    notifyListeners();
  }

  Future<void> loadMcp() async {
    final j = await api.get('/api/mcp');
    mcpServers = (j as List).whereType<Map>().map((e) => McpServer.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadArtifacts() async {
    final j = await api.get('/api/artifacts');
    artifacts = (j as List).whereType<Map>().map((e) => Artifact.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  Future<void> loadMemories() async {
    final j = await api.get('/api/memories');
    memories = (j as List).whereType<Map>().map((e) => Memory.fromJson(Map<String, dynamic>.from(e))).toList();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Model / endpoint selection
  // -------------------------------------------------------------------------

  void _ensureSelection() {
    if (endpoints.isEmpty) return;
    EndpointView? ep = endpoints.where((e) => e.id == selectedEndpointId).firstOrNull;
    if (ep == null) {
      ep = endpoints.where((e) => e.id == settings.defaultEndpointId).firstOrNull ?? endpoints.first;
      selectedEndpointId = ep.id;
      selectedModel = '';
    }
    final epModels = models.where((m) => m.endpointId == ep!.id).toList();
    final ids = epModels.map((m) => m.id).toSet();
    if (selectedModel.isEmpty || !ids.contains(selectedModel)) {
      final sonnet = epModels.where((m) => m.id == 'claude-sonnet-5-6').firstOrNull;
      if (settings.defaultModel != null && ids.contains(settings.defaultModel)) {
        selectedModel = settings.defaultModel!;
      } else if (ep.provider == 'anthropic' && sonnet != null) {
        selectedModel = sonnet.id;
      } else if (ep.defaultModel != null && ids.contains(ep.defaultModel)) {
        selectedModel = ep.defaultModel!;
      } else if (epModels.isNotEmpty) {
        selectedModel = epModels.first.id;
      } else if (ep.models.isNotEmpty) {
        selectedModel = ep.models.first;
      } else {
        selectedModel = ep.defaultModel ?? '';
      }
    }
  }

  void selectModel(ModelInfo m) {
    selectedEndpointId = m.endpointId;
    selectedModel = m.id;
    if (m.effortLevels.isNotEmpty && !m.effortLevels.contains(effort)) {
      effort = m.effortLevels.contains(settings.defaultEffort) ? settings.defaultEffort : m.effortLevels.first;
    } else if (m.effortLevels.isEmpty) {
      effort = 'medium';
    }
    notifyListeners();
  }

  void selectEndpoint(String id) {
    if (selectedEndpointId == id) return;
    selectedEndpointId = id;
    selectedModel = '';
    _ensureSelection();
    notifyListeners();
  }

  void setEffort(String value) {
    effort = value;
    notifyListeners();
  }

  void setThinking(bool value) {
    thinking = value;
    notifyListeners();
  }

  void setPermissionMode(String value) {
    permissionMode = value;
    notifyListeners();
  }

  void setWorkspacePath(String path) {
    workspacePath = path;
    notifyListeners();
  }

  void setWebSearchEnabled(bool value) {
    webSearchEnabled = value;
    notifyListeners();
  }

  void setDeepResearchEnabled(bool value) {
    deepResearchEnabled = value;
    notifyListeners();
  }

  void setSidebarVisible(bool value) {
    sidebarVisible = value;
    notifyListeners();
  }

  /// Open the right-hand artifact panel (docs, sheets, slides, whiteboard, design).
  /// Like the official app, opening it collapses the left sidebar to give the
  /// document room; closing it restores the sidebar.
  void openChatPanel([String? kind]) {
    if (sidebarVisible) {
      _sidebarWasVisible = true;
      sidebarVisible = false;
    }
    chatPanelOpen = true;
    if (kind != null && kind.isNotEmpty && kind != chatPanelKind) {
      chatPanelKind = kind;
      chatPanelTitle = 'Untitled';
      chatPanelBody = '';
    }
    notifyListeners();
  }

  void closeChatPanel() {
    chatPanelOpen = false;
    if (_sidebarWasVisible && !sidebarVisible) sidebarVisible = true;
    notifyListeners();
  }

  void toggleChatPanel([String? kind]) {
    if (chatPanelOpen && (kind == null || kind == chatPanelKind)) {
      closeChatPanel();
    } else {
      openChatPanel(kind);
    }
  }

  void setChatPanelKind(String kind) {
    chatPanelKind = kind;
    notifyListeners();
  }

  void cycleHomeMood() {
    homeMood = (homeMood + 1) % 3;
    greetingIndex++;
    notifyListeners();
  }

  void dismissPlanPill() {
    planPillDismissed = true;
    notifyListeners();
  }

  void openSettings([String? tab]) {
    settingsInitialTab = tab;
    commandPaletteOpen = false;
    section = 'settings';
    notifyListeners();
  }

  void toggleQuickEntry() {
    quickEntryOpen = !quickEntryOpen;
    notifyListeners();
  }

  void toggleCommandPalette() {
    commandPaletteOpen = !commandPaletteOpen;
    notifyListeners();
  }

  void toggleSideChat() {
    sideChatOpen = !sideChatOpen;
    notifyListeners();
  }

  void toggleSkill(String id) {
    if (selectedSkillIds.contains(id)) {
      selectedSkillIds.remove(id);
    } else {
      selectedSkillIds.add(id);
    }
    notifyListeners();
  }

  void addAttachment(AttachmentDraft a) {
    attachments = [...attachments, a];
    notifyListeners();
  }

  void removeAttachment(int index) {
    final next = [...attachments];
    if (index >= 0 && index < next.length) next.removeAt(index);
    attachments = next;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Navigation & chat lifecycle
  // -------------------------------------------------------------------------

  void setSection(String s) {
    if (s == 'code') {
      if (sessionMode != 'code') {
        sessionMode = 'code';
        activeConversation = null;
        messages = [];
        chatError = null;
        statusNotice = null;
        pendingCancel = false;
        _cancelRequested = false;
        live.clear();
        selectedSkillIds = [];
        attachments = [];
        effort = settings.defaultEffort;
        thinking = settings.defaultThinking;
        incognitoDraft = false;
      }
      section = 'code';
    } else {
      if (section == 'code' && s == 'chat') {
        sessionMode = 'chat';
        activeConversation = null;
        messages = [];
        chatError = null;
        statusNotice = null;
        live.clear();
        selectedSkillIds = [];
        attachments = [];
      }
      section = s;
    }
    notifyListeners();
  }

  void setCustomizeTab(int tab) {
    customizeTab = tab.clamp(0, 5);
    section = 'customize';
    notifyListeners();
  }

  void setSessionMode(String mode) {
    if (sessionMode == mode) return;
    sessionMode = mode;
    if (mode == 'code') {
      section = 'code';
    } else if (section == 'code') {
      section = 'chat';
    }
    activeConversation = null;
    messages = [];
    chatError = null;
    statusNotice = null;
    pendingCancel = false;
    _cancelRequested = false;
    live.clear();
    selectedSkillIds = [];
    attachments = [];
    effort = settings.defaultEffort;
    thinking = settings.defaultThinking;
    incognitoDraft = false;
    section = 'chat';
    notifyListeners();
  }

  void startNewChat({String? mode, String? projectId, bool clearProject = false, bool incognito = false}) {
    if (sending) return;
    if (mode != null) sessionMode = mode;
    section = sessionMode == 'code' ? 'code' : 'chat';
    activeConversation = null;
    messages = [];
    chatError = null;
    statusNotice = null;
    pendingCancel = false;
    _cancelRequested = false;
    live.clear();
    selectedSkillIds = [];
    attachments = [];
    effort = settings.defaultEffort;
    thinking = settings.defaultThinking;
    incognitoDraft = incognito;
    if (clearProject) {
      activeProjectId = null;
    } else if (projectId != null) {
      activeProjectId = projectId;
    }
    _ensureSelection();
    notifyListeners();
  }

  Future<void> openConversation(String id) async {
    if (sending) return;
    loadingConversation = true;
    chatError = null;
    live.clear();
    notifyListeners();
    try {
      final j = await api.getConversation(id);
      final detail = ConversationDetail.fromJson(Map<String, dynamic>.from(j as Map));
      final conv = detail.conversation;
      activeConversation = conv;
      messages = detail.messages;
      live.clear();
      section = 'chat';
      sessionMode = conv.mode;
      activeProjectId = conv.projectId;
      incognitoDraft = false;
      if (conv.endpointId.isNotEmpty) {
        selectedEndpointId = conv.endpointId;
        selectedModel = conv.model;
        if (endpoints.any((e) => e.id == conv.endpointId) && conv.model.isNotEmpty) {
          // Keep the conversation's endpoint/model even if the endpoint's model list changed.
        } else {
          _ensureSelection();
        }
      } else {
        _ensureSelection();
      }
      if (conv.effort.isNotEmpty) effort = conv.effort;
      thinking = conv.thinking;
      workspacePath = conv.workspacePath;
      permissionMode = conv.permissionMode;
      selectedSkillIds = [];
      attachments = [];
      chatError = null;
      statusNotice = null;
      pendingCancel = false;
      _cancelRequested = false;
      notifyListeners();
    } catch (e) {
      chatError = '$e';
      notifyListeners();
    } finally {
      loadingConversation = false;
      notifyListeners();
    }
  }

  Future<void> deleteConversation(String id) async {
    await api.delete('/api/conversations/$id');
    if (activeConversation?.id == id) {
      activeConversation = null;
      messages = [];
      live.clear();
      chatError = null;
    }
    await loadConversations();
    notifyListeners();
  }

  Future<void> renameConversation(String id, String title) async {
    await api.put('/api/conversations/$id', {'title': title});
    if (activeConversation?.id == id) activeConversation = activeConversation!.copyWith(title: title);
    await loadConversations();
    notifyListeners();
  }

  Future<String> exportConversationMarkdown(String id) async {
    return api.getText('/api/conversations/$id/export');
  }

  Future<void> updateActiveConversationModel() async {
    final conv = activeConversation;
    if (conv == null) return;
    try {
      final j = await api.put('/api/conversations/${conv.id}', {
        'endpoint_id': selectedEndpointId,
        'model': selectedModel,
        'effort': effort,
        'thinking': thinking,
      });
      if (j is Map) {
        activeConversation = Conversation.fromJson(Map<String, dynamic>.from(j));
        _upsertConversation(activeConversation!);
        notifyListeners();
      }
    } catch (_) {
      // Non-fatal: the next chat message will still use the selected model.
    }
  }

  Future<void> syncActiveConversationOptions() async {
    final conv = activeConversation;
    if (conv == null || conv.incognito) return;
    try {
      final j = await api.put('/api/conversations/${conv.id}', {
        'effort': effort,
        'thinking': thinking,
        'workspace_path': workspacePath,
        'permission_mode': permissionMode,
      });
      if (j is Map) {
        activeConversation = Conversation.fromJson(Map<String, dynamic>.from(j));
        _upsertConversation(activeConversation!);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> sendMessage(String text) async {
    if (sending) return;
    if (text.trim().isEmpty && attachments.isEmpty) return;
    await _runChat(message: text, drafts: attachments, isRegenerate: false);
  }

  Future<void> regenerateLast() async {
    if (sending || activeConversation == null) return;
    if (!messages.any((m) => m.role == 'user')) return;
    await _runChat(message: '', drafts: const [], isRegenerate: true);
  }

  /// Stops the in-flight assistant turn. Unlocks the composer immediately and
  /// asks the engine to stop streaming, keeping any partial output.
  Future<void> stopGeneration() async {
    if (!sending && !live.active) return;
    _cancelRequested = true;
    pendingCancel = false;
    statusNotice = 'Generation stopped';
    sending = false;
    live.clear();
    notifyListeners();

    final conv = activeConversation;
    if (conv == null) {
      // Brand-new chat: the conversation id arrives on the next `conversation`
      // event, where the cancel request will be sent.
      pendingCancel = true;
      return;
    }
    await _cancelTurn(conv.id);
  }

  Future<void> _cancelTurn(String id) async {
    try {
      await api.cancelConversationTurn(id);
    } catch (_) {
      // Best-effort: the stream may already have finished or the engine is gone.
    }
  }

  Future<void> _runChat({required String message, required List<AttachmentDraft> drafts, required bool isRegenerate}) async {
    if (selectedModel.isEmpty || selectedEndpointId.isEmpty) {
      chatError = 'Select a model before sending a message.';
      notifyListeners();
      return;
    }
    sending = true;
    chatError = null;
    statusNotice = null;
    pendingCancel = false;
    _cancelRequested = false;
    live.clear();
    final runToken = ++_runToken;
    if (!isRegenerate) attachments = [];
    notifyListeners();

    final request = ChatRequest(
      conversationId: activeConversation?.id,
      projectId: activeProjectId,
      endpointId: selectedEndpointId,
      model: selectedModel,
      message: message,
      attachments: drafts,
      skillIds: selectedSkillIds,
      effort: effort,
      thinking: thinking,
      incognito: activeConversation == null ? incognitoDraft : null,
      mode: sessionMode,
      workspacePath: workspacePath,
      permissionMode: permissionMode,
      webSearch: webSearchEnabled,
      deepResearch: deepResearchEnabled,
      styleId: settings.defaultStyle,
    );

    try {
      await for (final ev in api.streamChat(request)) {
        if (runToken != _runToken) break;
        _handleEvent(ev);
      }
      if (runToken == _runToken && live.active) {
        // Stream ended without a terminal event; keep whatever partial messages arrived.
        live.active = false;
      }
    } catch (e) {
      if (runToken == _runToken) {
        chatError = '$e';
        statusNotice = null;
        _cancelRequested = false;
        pendingCancel = false;
        live.clear();
      }
    } finally {
      if (runToken == _runToken) {
        sending = false;
        _cancelRequested = false;
        pendingCancel = false;
        live.active = false;
        live.runningTool = null;
        live.runningToolId = null;
        notifyListeners();
      }
      unawaited(refreshConversations());
      unawaited(_safe(loadArtifacts));
    }
  }

  void _upsertConversation(Conversation conv) {
    if (conv.incognito) return;
    final idx = conversations.indexWhere((c) => c.id == conv.id);
    if (idx >= 0) {
      conversations[idx] = conv;
    } else {
      conversations.insert(0, conv);
    }
  }

  void _appendMessage(Message msg) {
    final idx = messages.indexWhere((m) => m.id == msg.id);
    if (idx >= 0) {
      messages[idx] = msg;
    } else {
      messages = [...messages, msg];
    }
  }

  void _handleEvent(ChatEvent ev) {
    final d = ev.data;
    switch (ev.type) {
      case 'conversation':
        if (d['conversation'] is Map) {
          final conv = Conversation.fromJson(Map<String, dynamic>.from(d['conversation'] as Map));
          activeConversation = conv;
          sessionMode = conv.mode;
          incognitoDraft = conv.incognito;
          _upsertConversation(conv);
          if (pendingCancel) {
            pendingCancel = false;
            unawaited(_cancelTurn(conv.id));
          }
        }
        break;
      case 'user_message':
        if (d['message'] is Map) {
          _appendMessage(Message.fromJson(Map<String, dynamic>.from(d['message'] as Map)));
        }
        break;
      case 'history_reset':
        final idx = messages.lastIndexWhere((m) => m.role == 'user');
        messages = idx >= 0 ? messages.sublist(0, idx + 1) : [];
        live.clear();
        break;
      case 'title':
        final title = d['title'] as String?;
        if (title != null && activeConversation != null) {
          activeConversation = activeConversation!.copyWith(title: title);
          _upsertConversation(activeConversation!);
        }
        break;
      case 'message_start':
        live.start((d['iteration'] as num?)?.toInt() ?? 0);
        break;
      case 'block_start':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final kind = d['kind'] as String? ?? 'text';
        live.ensure(index, kind);
        break;
      case 'delta':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final b = live.ensure(index, 'text');
        b.text += d['text'] as String? ?? '';
        break;
      case 'thinking_delta':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final b = live.ensure(index, 'thinking');
        b.thinking += d['thinking'] as String? ?? '';
        break;
      case 'tool_start':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final b = live.ensure(index, 'tool_use');
        b.toolId = d['id'] as String? ?? '';
        b.toolName = d['name'] as String? ?? '';
        break;
      case 'tool_delta':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final b = live.ensure(index, 'tool_use');
        b.partialJson += d['partial_json'] as String? ?? '';
        break;
      case 'block_done':
        final index = (d['index'] as num?)?.toInt() ?? 0;
        final blockJson = d['block'];
        if (blockJson is Map) {
          final block = Block.fromJson(Map<String, dynamic>.from(blockJson));
          final b = live.ensure(index, block.type);
          if (block.type == 'text') b.text = block.text ?? b.text;
          if (block.type == 'thinking') b.thinking = block.thinking ?? b.thinking;
          if (block.type == 'tool_use') {
            b.toolId = block.id ?? b.toolId;
            b.toolName = block.name ?? b.toolName;
            b.partialJson = prettyJson(block.input);
          }
          b.done = true;
        }
        break;
      case 'tool_exec_start':
        live.runningTool = d['name'] as String?;
        live.runningToolId = d['id'] as String?;
        break;
      case 'tool_result':
        live.runningTool = null;
        live.runningToolId = null;
        break;
      case 'approval_request':
        pendingApproval = Map<String, dynamic>.from(d);
        notifyListeners();
        return;
      case 'approval_resolved':
        pendingApproval = null;
        break;
      case 'message':
        if (d['message'] is Map) {
          final msg = Message.fromJson(Map<String, dynamic>.from(d['message'] as Map));
          if (msg.role == 'assistant') live.clear();
          _appendMessage(msg);
        }
        break;
      case 'error':
        chatError = d['message'] as String? ?? 'The request failed.';
        statusNotice = null;
        _cancelRequested = false;
        pendingCancel = false;
        live.clear();
        break;
      case 'done':
        final cancelled = d['cancelled'] == true;
        final title = d['title'] as String?;
        if (title != null && activeConversation != null) {
          activeConversation = activeConversation!.copyWith(title: title);
          _upsertConversation(activeConversation!);
        }
        if (cancelled) {
          sending = false;
          _cancelRequested = false;
          pendingCancel = false;
          live.clear();
          statusNotice = 'Generation stopped';
        }
        break;
    }
    notifyListeners();
  }

  void clearChatError() {
    chatError = null;
    notifyListeners();
  }

  void clearStatusNotice() {
    statusNotice = null;
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Settings
  // -------------------------------------------------------------------------

  /// Public notifier so widgets outside this class can request a rebuild.
  void refresh() {
    notifyListeners();
  }

  Future<void> updateSettings(Map<String, dynamic> patch) async {
    final j = await api.patch('/api/settings', patch);
    if (j is Map) {
      settings = AppSettings.fromJson(Map<String, dynamic>.from(j));
      webSearchEnabled = settings.webSearchEnabled;
      deepResearchEnabled = settings.deepResearchEnabled;
      sidebarVisible = settings.sidebarVisible;
    }
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Endpoints
  // -------------------------------------------------------------------------

  Future<EndpointView> saveEndpoint({String? id, required Map<String, dynamic> body}) async {
    final j = id == null ? await api.post('/api/endpoints', body) : await api.put('/api/endpoints/$id', body);
    final view = EndpointView.fromJson(Map<String, dynamic>.from(j as Map));
    await Future.wait([loadEndpoints(), loadModels(), loadSettings()]);
    _ensureSelection();
    notifyListeners();
    return view;
  }

  Future<void> deleteEndpoint(String id) async {
    await api.delete('/api/endpoints/$id');
    if (selectedEndpointId == id) {
      selectedEndpointId = '';
      selectedModel = '';
    }
    await Future.wait([loadEndpoints(), loadModels()]);
    _ensureSelection();
    notifyListeners();
  }

  Future<Map<String, dynamic>> testEndpoint(String id) async {
    final j = await api.post('/api/endpoints/$id/test');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<void> refreshEndpointModels(String id) async {
    await api.post('/api/endpoints/$id/models/refresh');
    await Future.wait([loadEndpoints(), loadModels()]);
    _ensureSelection();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Projects
  // -------------------------------------------------------------------------

  Future<void> createProject({required String name, required String description, required String instructions}) async {
    await api.post('/api/projects', {'name': name, 'description': description, 'instructions': instructions});
    await loadProjects();
  }

  Future<void> updateProject(String id, {required String name, required String description, required String instructions}) async {
    await api.put('/api/projects/$id', {'name': name, 'description': description, 'instructions': instructions});
    await loadProjects();
  }

  Future<void> deleteProject(String id) async {
    await api.delete('/api/projects/$id');
    if (activeProjectId == id) activeProjectId = null;
    await Future.wait([loadProjects(), loadConversations()]);
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Skills
  // -------------------------------------------------------------------------

  Future<void> saveSkill({String? id, required String name, required String description, required String content, bool enabled = true}) async {
    final body = {'name': name, 'description': description, 'content': content, 'enabled': enabled};
    if (id == null) {
      await api.post('/api/skills', body);
    } else {
      await api.put('/api/skills/$id', body);
    }
    await loadSkills();
  }

  Future<Skill> toggleSkillEnabled(String id) async {
    final j = await api.post('/api/skills/$id/toggle');
    await loadSkills();
    return Skill.fromJson(Map<String, dynamic>.from(j as Map));
  }

  Future<void> deleteSkill(String id) async {
    await api.delete('/api/skills/$id');
    selectedSkillIds.remove(id);
    await loadSkills();
  }

  Future<Skill> importSkillFile(String path, {String? name}) async {
    final j = await api.post('/api/skills/import_file', {'path': path, if (name != null && name.isNotEmpty) 'name': name});
    await loadSkills();
    return Skill.fromJson(Map<String, dynamic>.from(j as Map));
  }

  // -------------------------------------------------------------------------
  // MCP
  // -------------------------------------------------------------------------

  Future<void> createMcp(Map<String, dynamic> body) async {
    await api.post('/api/mcp', body);
    await loadMcp();
  }

  Future<void> updateMcp(String id, Map<String, dynamic> body) async {
    await api.put('/api/mcp/$id', body);
    await loadMcp();
  }

  Future<void> deleteMcp(String id) async {
    await api.delete('/api/mcp/$id');
    await loadMcp();
  }

  Future<void> connectMcp(String id) async {
    await api.post('/api/mcp/$id/connect');
    await loadMcp();
  }

  Future<void> disconnectMcp(String id) async {
    await api.post('/api/mcp/$id/disconnect');
    await loadMcp();
  }

  Future<Map<String, dynamic>> callMcpTool(String serverId, String tool, Map<String, dynamic> arguments) async {
    final j = await api.post('/api/mcp/$serverId/call', {'tool': tool, 'arguments': arguments});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> readMcpResource(String serverId, String uri) async {
    final j = await api.post('/api/mcp/$serverId/read_resource', {'uri': uri});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> getMcpPrompt(String serverId, String name, Map<String, dynamic> arguments) async {
    final j = await api.post('/api/mcp/$serverId/get_prompt', {'name': name, 'arguments': arguments});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<List<McpServer>> importMcpConfig(String configJson) async {
    final decoded = _decodeJson(configJson);
    final j = await api.post('/api/mcp/import', decoded);
    await loadMcp();
    return (j as List).whereType<Map>().map((e) => McpServer.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  dynamic _decodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (e) {
      throw ApiException('Invalid JSON: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Memories
  // -------------------------------------------------------------------------

  Future<void> addMemory(String content) async {
    await api.post('/api/memories', {'content': content});
    await loadMemories();
  }

  Future<void> deleteMemory(String id) async {
    await api.delete('/api/memories/$id');
    await loadMemories();
  }

  // -------------------------------------------------------------------------
  // Filesystem helpers
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> fsList(String path) async {
    final j = await api.get('/api/fs/list', query: {'path': path});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> fsTree(String path) async {
    final j = await api.get('/api/fs/tree', query: {'path': path});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> fsReadFile(String path) async {
    final j = await api.get('/api/fs/file', query: {'path': path});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<void> fsWriteFile(String path, String content) async {
    await api.post('/api/fs/file', {'path': path, 'content': content});
  }

  Future<Map<String, dynamic>> fsRoots() async {
    final j = await api.get('/api/fs/roots');
    return Map<String, dynamic>.from(j as Map);
  }

  // -------------------------------------------------------------------------
  // Interactive approvals / conversation actions
  // -------------------------------------------------------------------------

  Future<void> resolveApproval(bool approved) async {
    final pending = pendingApproval;
    if (pending == null) return;
    pendingApproval = null;
    notifyListeners();
    await api.post('/api/chat/approval', {'id': pending['id'], 'approved': approved});
  }

  Future<void> editMessage(String conversationId, String messageId, String content, {bool truncate = true}) async {
    await api.put('/api/conversations/$conversationId/messages/$messageId', {'content': content, 'truncate': truncate});
    if (activeConversation?.id == conversationId) {
      final j = await api.getConversation(conversationId);
      final detail = ConversationDetail.fromJson(Map<String, dynamic>.from(j as Map));
      activeConversation = detail.conversation;
      messages = detail.messages;
    }
    notifyListeners();
  }

  Future<void> deleteMessage(String conversationId, String messageId) async {
    await api.delete('/api/conversations/$conversationId/messages/$messageId');
    await openConversation(conversationId);
  }

  Future<Conversation> branchConversation(String conversationId, {String? messageId, String? title}) async {
    final j = await api.post('/api/conversations/$conversationId/branch', {
      if (messageId != null) 'message_id': messageId,
      if (title != null) 'title': title,
    });
    final detail = ConversationDetail.fromJson(Map<String, dynamic>.from(j as Map));
    await loadConversations();
    await openConversation(detail.conversation.id);
    return detail.conversation;
  }

  Future<void> sendFeedback(String conversationId, String messageId, String rating, {String? comment}) async {
    await api.post('/api/conversations/$conversationId/messages/$messageId/feedback', {
      'rating': rating,
      if (comment != null) 'comment': comment,
    });
  }

  Future<String> shareConversation(String conversationId) async {
    final j = await api.post('/api/conversations/$conversationId/share');
    final token = (j as Map)['token'] as String? ?? '';
    return '${api.baseUrl}/api/shared/$token';
  }

  // -------------------------------------------------------------------------
  // Plugins / styles / scheduled / artifacts / project files
  // -------------------------------------------------------------------------

  Future<void> installPlugin({String? id, String? path, Map<String, dynamic>? manifest}) async {
    await api.post('/api/plugins/install', {
      if (id != null) 'id': id,
      if (path != null) 'path': path,
      if (manifest != null) 'manifest': manifest,
    });
    await loadPlugins();
  }

  Future<void> savePlugin({String? id, required Map<String, dynamic> body}) async {
    if (id == null) {
      await api.post('/api/plugins', body);
    } else {
      await api.put('/api/plugins/$id', body);
    }
    await loadPlugins();
  }

  Future<void> deletePlugin(String id) async {
    await api.delete('/api/plugins/$id');
    await loadPlugins();
  }

  Future<void> togglePlugin(String id) async {
    await api.post('/api/plugins/$id/toggle');
    await loadPlugins();
  }

  Future<void> addMarketplace(String name, String url) async {
    await api.post('/api/plugin-marketplaces', {'name': name, 'url': url});
    await loadPlugins();
  }

  Future<void> refreshMarketplace(String id) async {
    await api.post('/api/plugin-marketplaces/$id/refresh');
    await loadPlugins();
  }

  Future<void> deleteMarketplace(String id) async {
    await api.delete('/api/plugin-marketplaces/$id');
    await loadPlugins();
  }

  Future<void> saveStyle({String? id, required String name, required String description, required String instructions}) async {
    final body = {'name': name, 'description': description, 'instructions': instructions};
    if (id == null) {
      await api.post('/api/styles', body);
    } else {
      await api.put('/api/styles/$id', body);
    }
    await loadStyles();
  }

  Future<void> deleteStyle(String id) async {
    await api.delete('/api/styles/$id');
    await loadStyles();
  }

  Future<void> createScheduledTask(Map<String, dynamic> body) async {
    await api.post('/api/scheduled-tasks', body);
    await loadScheduledTasks();
  }

  Future<void> updateScheduledTask(String id, Map<String, dynamic> body) async {
    await api.put('/api/scheduled-tasks/$id', body);
    await loadScheduledTasks();
  }

  Future<void> deleteScheduledTask(String id) async {
    await api.delete('/api/scheduled-tasks/$id');
    await loadScheduledTasks();
  }

  Future<void> toggleScheduledTask(String id) async {
    await api.post('/api/scheduled-tasks/$id/toggle');
    await loadScheduledTasks();
  }

  Future<Map<String, dynamic>> runScheduledTask(String id) async {
    final j = await api.post('/api/scheduled-tasks/$id/run');
    await loadScheduledTasks();
    return Map<String, dynamic>.from(j as Map);
  }

  Future<List<ScheduledRun>> scheduledRuns(String id) async {
    final j = await api.get('/api/scheduled-tasks/$id/runs');
    return (j as List).whereType<Map>().map((e) => ScheduledRun.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> addProjectFile(String projectId, Map<String, dynamic> body) async {
    await api.post('/api/projects/$projectId/files', body);
    await loadProjectFiles(projectId);
  }

  Future<void> deleteProjectFile(String projectId, String fileId) async {
    await api.delete('/api/projects/$projectId/files/$fileId');
    await loadProjectFiles(projectId);
  }

  Future<SavedArtifact> saveArtifact({required String title, required String language, required String code, String? conversationId, String? messageId}) async {
    final j = await api.post('/api/saved-artifacts', {
      'title': title,
      'language': language,
      'code': code,
      if (conversationId != null) 'conversation_id': conversationId,
      if (messageId != null) 'message_id': messageId,
    });
    await loadSavedArtifacts();
    return SavedArtifact.fromJson(Map<String, dynamic>.from(j as Map));
  }

  Future<void> deleteSavedArtifact(String id) async {
    await api.delete('/api/saved-artifacts/$id');
    await loadSavedArtifacts();
  }

  Future<Map<String, dynamic>> openArtifact({required String title, required String language, required String code}) async {
    final j = await api.post('/api/artifacts/open', {'title': title, 'language': language, 'code': code});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> exportArtifact({required String title, required String language, required String code}) async {
    final j = await api.post('/api/artifacts/export', {'title': title, 'language': language, 'code': code});
    return Map<String, dynamic>.from(j as Map);
  }

  // -------------------------------------------------------------------------
  // Extended platform features
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> speakText(String text) async {
    final j = await api.post('/api/voice/speak', {'text': text});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> listenDictation({int seconds = 6}) async {
    final j = await api.post('/api/voice/listen', {'seconds': seconds});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<void> reloadMcp() async {
    await api.post('/api/mcp/reload');
    await loadMcp();
  }

  Future<Map<String, dynamic>> exportData() async {
    final j = await api.get('/api/export');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> importData(dynamic data, {String mode = 'merge'}) async {
    final j = await api.post('/api/import', {'data': data, 'mode': mode});
    await reloadAll();
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> exportTemplate(String format) async {
    final j = await api.post('/api/templates/export', {'format': format});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> getDiagnostics() async {
    final j = await api.get('/api/diagnostics');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> checkUpdates() async {
    final j = await api.get('/api/updates/check');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<void> clearCache() async {
    await api.post('/api/maintenance/clear-cache', {'confirm': true});
  }

  Future<void> resetAppData({bool keepAccount = true}) async {
    await api.post('/api/maintenance/reset', {'confirm': true, 'keep_account': keepAccount});
    await reloadAll();
  }

  Future<Map<String, dynamic>> remoteStatus() async {
    final j = await api.get('/api/remote/status');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> toggleRemote(bool enabled) async {
    final j = await api.post('/api/remote/pair', {'enabled': enabled});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> enterprisePolicy() async {
    final j = await api.get('/api/enterprise/policy');
    return Map<String, dynamic>.from(j as Map);
  }

  Future<List<Map<String, dynamic>>> searchWeb(String q, {int count = 8}) async {
    final j = await api.get('/api/web/search', query: {'q': q, 'count': '$count'});
    final m = Map<String, dynamic>.from(j as Map);
    return (m['results'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> gitAction(String path, String action, [Map<String, dynamic>? args]) async {
    final j = await api.post('/api/workspace/git', {'path': path, 'action': action, if (args != null) 'args': args});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> runTerminal(String command, {String? path, int timeoutMs = 30000}) async {
    final j = await api.post('/api/workspace/terminal', {'command': command, if (path != null) 'path': path, 'timeout_ms': timeoutMs});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> workspaceFs(String action, Map<String, dynamic> body) async {
    final j = await api.post('/api/workspace/fs/$action', body);
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> workspaceSearch(String path, String q, {bool regex = false}) async {
    final j = await api.get('/api/workspace/fs/search', query: {'path': path, 'q': q, 'regex': '$regex'});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> workspacePreview(String path) async {
    final j = await api.get('/api/workspace/fs/preview', query: {'path': path});
    return Map<String, dynamic>.from(j as Map);
  }

  Future<Map<String, dynamic>> openPreview({String? path, String? content, String? language, String? title}) async {
    final j = await api.post('/api/workspace/preview/open', {
      if (path != null) 'path': path,
      if (content != null) 'content': content,
      if (language != null) 'language': language,
      if (title != null) 'title': title,
    });
    return Map<String, dynamic>.from(j as Map);
  }
}
