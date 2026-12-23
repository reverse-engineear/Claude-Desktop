import 'dart:convert';

int _asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

bool _asBool(dynamic v, [bool fallback = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == 'true' || v == '1';
  return fallback;
}

String _asString(dynamic v, [String fallback = '']) => v == null ? fallback : '$v';

Map<String, String> _stringMap(dynamic v) {
  if (v is Map) {
    return v.map((k, val) => MapEntry('$k', '$val'));
  }
  return <String, String>{};
}

List<String> _stringList(dynamic v) {
  if (v is List) return v.map((e) => '$e').toList();
  return <String>[];
}

class EndpointView {
  final String id;
  final String name;
  final String provider;
  final String baseUrl;
  final bool hasApiKey;
  final String apiKeyHint;
  final List<String> models;
  final String? defaultModel;
  final Map<String, String> headers;
  final String createdAt;

  EndpointView({
    required this.id,
    required this.name,
    required this.provider,
    required this.baseUrl,
    required this.hasApiKey,
    required this.apiKeyHint,
    required this.models,
    required this.defaultModel,
    required this.headers,
    required this.createdAt,
  });

  factory EndpointView.fromJson(Map<String, dynamic> j) => EndpointView(
        id: _asString(j['id']),
        name: _asString(j['name']),
        provider: _asString(j['provider'], 'anthropic'),
        baseUrl: _asString(j['base_url']),
        hasApiKey: _asBool(j['has_api_key']),
        apiKeyHint: _asString(j['api_key_hint']),
        models: _stringList(j['models']),
        defaultModel: j['default_model'] as String?,
        headers: _stringMap(j['headers']),
        createdAt: _asString(j['created_at']),
      );

  bool get isAnthropic => provider == 'anthropic';
}

class ModelInfo {
  final String id;
  final String name;
  final String description;
  final String badge;
  final String provider;
  final String endpointId;
  final String endpointName;
  final int contextWindow;
  final List<String> capabilities;
  final List<String> effortLevels;

  ModelInfo({
    required this.id,
    required this.name,
    required this.description,
    required this.badge,
    required this.provider,
    required this.endpointId,
    required this.endpointName,
    required this.contextWindow,
    required this.capabilities,
    required this.effortLevels,
  });

  factory ModelInfo.fromJson(Map<String, dynamic> j) => ModelInfo(
        id: _asString(j['id']),
        name: _asString(j['name'], _asString(j['id'])),
        description: _asString(j['description']),
        badge: _asString(j['badge']),
        provider: _asString(j['provider']),
        endpointId: _asString(j['endpoint_id']),
        endpointName: _asString(j['endpoint_name']),
        contextWindow: _asInt(j['context_window']),
        capabilities: _stringList(j['capabilities']),
        effortLevels: _stringList(j['effort_levels']),
      );
}

class Project {
  final String id;
  final String name;
  final String description;
  final String instructions;
  final String createdAt;
  final String updatedAt;
  final int conversationCount;

  Project({
    required this.id,
    required this.name,
    required this.description,
    required this.instructions,
    required this.createdAt,
    required this.updatedAt,
    required this.conversationCount,
  });

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: _asString(j['id']),
        name: _asString(j['name']),
        description: _asString(j['description']),
        instructions: _asString(j['instructions']),
        createdAt: _asString(j['created_at']),
        updatedAt: _asString(j['updated_at']),
        conversationCount: _asInt(j['conversation_count']),
      );
}

class Conversation {
  final String id;
  String title;
  final String? projectId;
  String endpointId;
  String model;
  final String systemPrompt;
  String effort;
  bool thinking;
  final bool incognito;
  String mode;
  final String workspacePath;
  final String permissionMode;
  final String createdAt;
  final String updatedAt;
  final int messageCount;

  Conversation({
    required this.id,
    required this.title,
    required this.projectId,
    required this.endpointId,
    required this.model,
    required this.systemPrompt,
    required this.effort,
    required this.thinking,
    required this.incognito,
    required this.mode,
    required this.workspacePath,
    required this.permissionMode,
    required this.createdAt,
    required this.updatedAt,
    required this.messageCount,
  });

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
        id: _asString(j['id']),
        title: _asString(j['title'], 'New chat'),
        projectId: j['project_id'] as String?,
        endpointId: _asString(j['endpoint_id']),
        model: _asString(j['model']),
        systemPrompt: _asString(j['system_prompt']),
        effort: _asString(j['effort'], 'medium'),
        thinking: _asBool(j['thinking']),
        incognito: _asBool(j['incognito']),
        mode: _asString(j['mode'], 'chat'),
        workspacePath: _asString(j['workspace_path']),
        permissionMode: _asString(j['permission_mode'], 'ask'),
        createdAt: _asString(j['created_at']),
        updatedAt: _asString(j['updated_at']),
        messageCount: _asInt(j['message_count']),
      );

  Conversation copyWith({String? title}) => Conversation(
        id: id,
        title: title ?? this.title,
        projectId: projectId,
        endpointId: endpointId,
        model: model,
        systemPrompt: systemPrompt,
        effort: effort,
        thinking: thinking,
        incognito: incognito,
        mode: mode,
        workspacePath: workspacePath,
        permissionMode: permissionMode,
        createdAt: createdAt,
        updatedAt: updatedAt,
        messageCount: messageCount,
      );
}

class ToolImage {
  final String mediaType;
  final String data;

  const ToolImage({required this.mediaType, required this.data});

  factory ToolImage.fromJson(Map<String, dynamic> j) => ToolImage(
        mediaType: _asString(j['media_type'], 'image/png'),
        data: _asString(j['data']),
      );

  Map<String, dynamic> toJson() => {'media_type': mediaType, 'data': data};
}

class Block {
  final String type;
  final String? text;
  final String? name;
  final String? thinking;
  final String? signature;
  final String? id;
  final dynamic input;
  final String? toolUseId;
  final String? content;
  final bool isError;
  final String? mime;
  final String? data;
  final List<ToolImage> images;

  Block({
    required this.type,
    this.text,
    this.name,
    this.thinking,
    this.signature,
    this.id,
    this.input,
    this.toolUseId,
    this.content,
    this.isError = false,
    this.mime,
    this.data,
    this.images = const [],
  });

  factory Block.fromJson(Map<String, dynamic> j) => Block(
        type: _asString(j['type'], 'text'),
        text: j['text'] as String? ?? j['message'] as String?,
        name: j['name'] as String?,
        thinking: j['thinking'] as String?,
        signature: j['signature'] as String?,
        id: j['id'] as String?,
        input: j['input'],
        toolUseId: j['tool_use_id'] as String?,
        content: j['content'] as String?,
        isError: _asBool(j['is_error']),
        mime: j['mime'] as String?,
        data: j['data'] as String?,
        images: (j['images'] is List)
            ? (j['images'] as List).whereType<Map>().map((e) => ToolImage.fromJson(Map<String, dynamic>.from(e))).toList()
            : const [],
      );

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'type': type};
    switch (type) {
      case 'text':
        map['text'] = text ?? '';
        if (name != null) map['name'] = name;
        break;
      case 'thinking':
        map['thinking'] = thinking ?? '';
        if (signature != null) map['signature'] = signature;
        break;
      case 'tool_use':
        map['id'] = id ?? '';
        map['name'] = name ?? '';
        map['input'] = input ?? <String, dynamic>{};
        break;
      case 'tool_result':
        map['tool_use_id'] = toolUseId ?? '';
        map['name'] = name ?? '';
        map['content'] = content ?? '';
        map['is_error'] = isError;
        if (images.isNotEmpty) map['images'] = images.map((e) => e.toJson()).toList();
        break;
      case 'attachment':
        map['name'] = name ?? 'attachment';
        map['mime'] = mime ?? 'text/plain';
        if (text != null) map['text'] = text;
        if (data != null) map['data'] = data;
        break;
      case 'error':
        map['message'] = text ?? '';
        break;
      case 'image':
        map['name'] = name ?? 'image';
        map['mime'] = mime ?? 'image/png';
        if (data != null) map['data'] = data;
        break;
    }
    return map;
  }
}

class Message {
  final String id;
  final String conversationId;
  final String role;
  final List<Block> blocks;
  final String? endpointId;
  final String? model;
  final String createdAt;

  Message({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.blocks,
    this.endpointId,
    this.model,
    required this.createdAt,
  });

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: _asString(j['id']),
        conversationId: _asString(j['conversation_id']),
        role: _asString(j['role'], 'user'),
        blocks: (j['blocks'] as List? ?? const [])
            .whereType<Map>()
            .map((b) => Block.fromJson(Map<String, dynamic>.from(b)))
            .toList(),
        endpointId: j['endpoint_id'] as String?,
        model: j['model'] as String?,
        createdAt: _asString(j['created_at']),
      );
}

class ConversationDetail {
  final Conversation conversation;
  final List<Message> messages;

  ConversationDetail({required this.conversation, required this.messages});

  factory ConversationDetail.fromJson(Map<String, dynamic> j) => ConversationDetail(
        conversation: Conversation.fromJson(j),
        messages: (j['messages'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => Message.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
      );
}

class Skill {
  final String id;
  final String name;
  final String description;
  final String content;
  final bool enabled;
  final String source;
  final String createdAt;
  final String updatedAt;

  Skill({
    required this.id,
    required this.name,
    required this.description,
    required this.content,
    required this.enabled,
    required this.source,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Skill.fromJson(Map<String, dynamic> j) => Skill(
        id: _asString(j['id']),
        name: _asString(j['name']),
        description: _asString(j['description']),
        content: _asString(j['content']),
        enabled: _asBool(j['enabled'], true),
        source: _asString(j['source'], 'user'),
        createdAt: _asString(j['created_at']),
        updatedAt: _asString(j['updated_at']),
      );
}

class McpServer {
  final String id;
  final String name;
  final String transport;
  final String command;
  final List<String> args;
  final Map<String, String> env;
  final String url;
  final Map<String, String> headers;
  final bool enabled;
  final String status;
  final String? lastError;
  final List<Map<String, dynamic>> tools;
  final List<Map<String, dynamic>> resources;
  final List<Map<String, dynamic>> prompts;
  final Map<String, dynamic>? serverInfo;
  final String? protocolVersion;
  final String createdAt;
  final String updatedAt;

  McpServer({
    required this.id,
    required this.name,
    required this.transport,
    required this.command,
    required this.args,
    required this.env,
    required this.url,
    required this.headers,
    required this.enabled,
    required this.status,
    required this.lastError,
    required this.tools,
    required this.resources,
    required this.prompts,
    required this.serverInfo,
    required this.protocolVersion,
    required this.createdAt,
    required this.updatedAt,
  });

  factory McpServer.fromJson(Map<String, dynamic> j) => McpServer(
        id: _asString(j['id']),
        name: _asString(j['name']),
        transport: _asString(j['transport'], 'stdio'),
        command: _asString(j['command']),
        args: _stringList(j['args']),
        env: _stringMap(j['env']),
        url: _asString(j['url']),
        headers: _stringMap(j['headers']),
        enabled: _asBool(j['enabled'], true),
        status: _asString(j['status'], 'disconnected'),
        lastError: j['last_error'] as String?,
        tools: _mapList(j['tools']),
        resources: _mapList(j['resources']),
        prompts: _mapList(j['prompts']),
        serverInfo: j['server_info'] is Map ? Map<String, dynamic>.from(j['server_info'] as Map) : null,
        protocolVersion: j['protocol_version'] as String?,
        createdAt: _asString(j['created_at']),
        updatedAt: _asString(j['updated_at']),
      );
}

List<Map<String, dynamic>> _mapList(dynamic v) {
  if (v is List) {
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
  return <Map<String, dynamic>>[];
}

class Memory {
  final String id;
  final String content;
  final String createdAt;

  Memory({required this.id, required this.content, required this.createdAt});

  factory Memory.fromJson(Map<String, dynamic> j) => Memory(
        id: _asString(j['id']),
        content: _asString(j['content']),
        createdAt: _asString(j['created_at']),
      );
}

class Artifact {
  final String id;
  final String conversationId;
  final String conversationTitle;
  final String messageId;
  final String title;
  final String language;
  final String code;
  final String createdAt;

  Artifact({
    required this.id,
    required this.conversationId,
    required this.conversationTitle,
    required this.messageId,
    required this.title,
    required this.language,
    required this.code,
    required this.createdAt,
  });

  factory Artifact.fromJson(Map<String, dynamic> j) => Artifact(
        id: _asString(j['id']),
        conversationId: _asString(j['conversation_id']),
        conversationTitle: _asString(j['conversation_title']),
        messageId: _asString(j['message_id']),
        title: _asString(j['title']),
        language: _asString(j['language']),
        code: _asString(j['code']),
        createdAt: _asString(j['created_at']),
      );
}

class AppSettings {
  String theme;
  String displayName;
  String? defaultEndpointId;
  String? defaultModel;
  String customInstructions;
  bool memoryEnabled;
  bool sendOnEnter;
  bool showThinking;
  bool defaultThinking;
  String defaultEffort;
  bool enableFetchUrl;
  bool showToolDetails;
  bool computerUseEnabled;

  AppSettings({
    this.theme = 'system',
    this.displayName = 'there',
    this.defaultEndpointId,
    this.defaultModel,
    this.customInstructions = '',
    this.memoryEnabled = true,
    this.sendOnEnter = true,
    this.showThinking = true,
    this.defaultThinking = false,
    this.defaultEffort = 'medium',
    this.enableFetchUrl = true,
    this.showToolDetails = true,
    this.computerUseEnabled = false,
  });

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        theme: _asString(j['theme'], 'system'),
        displayName: _asString(j['display_name'], 'there'),
        defaultEndpointId: j['default_endpoint_id'] as String?,
        defaultModel: j['default_model'] as String?,
        customInstructions: _asString(j['custom_instructions']),
        memoryEnabled: _asBool(j['memory_enabled'], true),
        sendOnEnter: _asBool(j['send_on_enter'], true),
        showThinking: _asBool(j['show_thinking'], true),
        defaultThinking: _asBool(j['default_thinking']),
        defaultEffort: _asString(j['default_effort'], 'medium'),
        enableFetchUrl: _asBool(j['enable_fetch_url'], true),
        showToolDetails: _asBool(j['show_tool_details'], true),
        computerUseEnabled: _asBool(j['computer_use_enabled']),
      );
}

class AttachmentDraft {
  final String name;
  final String? path;
  final String? content;
  final String? mime;
  final int size;

  AttachmentDraft({required this.name, this.path, this.content, this.mime, this.size = 0});

  Map<String, dynamic> toJson() => {
        'name': name,
        if (path != null) 'path': path,
        if (content != null) 'content': content,
        if (mime != null) 'mime': mime,
      };
}

class ChatRequest {
  final String? conversationId;
  final String? projectId;
  final String? endpointId;
  final String? model;
  final String message;
  final List<AttachmentDraft> attachments;
  final List<String> skillIds;
  final List<String>? mcpServerIds;
  final String? effort;
  final bool? thinking;
  final bool? incognito;
  final String? mode;
  final String? workspacePath;
  final String? permissionMode;

  ChatRequest({
    this.conversationId,
    this.projectId,
    this.endpointId,
    this.model,
    this.message = '',
    this.attachments = const [],
    this.skillIds = const [],
    this.mcpServerIds,
    this.effort,
    this.thinking,
    this.incognito,
    this.mode,
    this.workspacePath,
    this.permissionMode,
  });

  Map<String, dynamic> toJson() => {
        if (conversationId != null) 'conversation_id': conversationId,
        if (projectId != null) 'project_id': projectId,
        if (endpointId != null) 'endpoint_id': endpointId,
        if (model != null) 'model': model,
        'message': message,
        'attachments': attachments.map((a) => a.toJson()).toList(),
        'skill_ids': skillIds,
        if (mcpServerIds != null) 'mcp_server_ids': mcpServerIds,
        if (effort != null) 'effort': effort,
        if (thinking != null) 'thinking': thinking,
        if (incognito != null) 'incognito': incognito,
        if (mode != null) 'mode': mode,
        if (workspacePath != null) 'workspace_path': workspacePath,
        if (permissionMode != null) 'permission_mode': permissionMode,
      };
}

class ChatEvent {
  final String type;
  final Map<String, dynamic> data;

  ChatEvent(this.type, this.data);

  factory ChatEvent.fromJson(Map<String, dynamic> j) {
    final copy = Map<String, dynamic>.from(j);
    final type = _asString(copy.remove('type'), 'unknown');
    return ChatEvent(type, copy);
  }
}

class LiveBlock {
  final String kind;
  String text;
  String thinking;
  String toolId;
  String toolName;
  String partialJson;
  String content;
  bool isError;
  bool done;

  LiveBlock({
    required this.kind,
    this.text = '',
    this.thinking = '',
    this.toolId = '',
    this.toolName = '',
    this.partialJson = '',
    this.content = '',
    this.isError = false,
    this.done = false,
  });

  dynamic get parsedInput {
    final raw = partialJson.trim();
    if (raw.isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(raw);
    } catch (_) {
      return <String, dynamic>{'__raw_arguments': raw};
    }
  }
}

class LiveState {
  bool active = false;
  List<LiveBlock> blocks = [];
  int iteration = 0;
  String? runningTool;
  String? runningToolId;

  void start(int iteration) {
    active = true;
    blocks = [];
    this.iteration = iteration;
    runningTool = null;
    runningToolId = null;
  }

  LiveBlock ensure(int index, String kind) {
    while (blocks.length <= index) {
      blocks.add(LiveBlock(kind: kind));
    }
    return blocks[index];
  }

  void clear() {
    active = false;
    blocks = [];
    runningTool = null;
    runningToolId = null;
    iteration = 0;
  }
}

// ---------------------------------------------------------------------------
// Small helpers shared by the UI
// ---------------------------------------------------------------------------

String prettyJson(dynamic value) {
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } catch (_) {
    return '$value';
  }
}

DateTime? parseTime(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  return DateTime.tryParse(iso)?.toLocal();
}

String relativeTime(String? iso) {
  final t = parseTime(iso);
  if (t == null) return '';
  final now = DateTime.now();
  final diff = now.difference(t);
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

String dayGroupLabel(String? iso) {
  final t = parseTime(iso);
  if (t == null) return 'Older';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff <= 7) return 'Previous 7 days';
  if (diff <= 30) return 'Previous 30 days';
  return 'Older';
}

String formatDate(String? iso) {
  final t = parseTime(iso);
  if (t == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[t.month - 1]} ${t.day}, ${t.year}';
}
