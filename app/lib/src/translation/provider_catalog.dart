/// 内置的第三方翻译服务商预设。
///
/// **只收第三方服务**：本应用不提供任何自建/托管翻译后端，全部走用户自己的
/// API Key 调各家公开 API。
///
/// endpoint 基址取自 Vimpo 1.7.5（`/Applications/Vimpo.app`）二进制里的
/// `https://…` 字面量，不是凭印象写的；具体路径按各家公开的 OpenAI 兼容文档补全，
/// 并在设置页保持可编辑——填错也能自己改。
///
/// 只收 **OpenAI Chat Completions 协议** 的服务：本项目的 provider 只会这一种协议。
/// Anthropic 的 `/v1/messages` 是另一套协议，因此不在表内——要做需要单独实现，
/// 塞进来只会让人填好了却调不通。
library;

/// 一家第三方服务商的预设。
class TranslationVendorPreset {
  const TranslationVendorPreset({
    required this.id,
    required this.name,
    required this.endpoint,
    this.defaultModel = '',
    this.models = const <String>[],
    this.note,
  });

  /// 稳定标识，用于回显当前选中项。
  final String id;

  /// 界面上显示的名字。
  final String name;

  /// Chat Completions 完整地址。
  final String endpoint;

  /// 选中时自动填入的模型名。为空表示该家需要用户自己填（例如火山方舟的接入点 ID）。
  final String defaultModel;

  /// 常用模型，仅用于界面提示。
  final List<String> models;

  /// 额外的说明文案。
  final String? note;
}

/// 一键可选的第三方服务商。
///
/// 顺序按"通用性 + 国内可用性"排，OpenAI 放最前保持与历史默认一致。
const List<TranslationVendorPreset> kTranslationVendorPresets =
    <TranslationVendorPreset>[
      TranslationVendorPreset(
        id: 'openai',
        name: 'OpenAI',
        endpoint: 'https://api.openai.com/v1/chat/completions',
        defaultModel: 'gpt-5.4-mini',
        models: <String>[
          'gpt-5.4-mini',
          'gpt-6-luna',
          'gpt-6-astra',
          'gpt-6.1-sol',
        ],
      ),
      TranslationVendorPreset(
        id: 'deepseek',
        name: 'DeepSeek',
        endpoint: 'https://api.deepseek.com/v1/chat/completions',
        defaultModel: 'deepseek-v4-pro',
        models: <String>['deepseek-v4-pro', 'deepseek-flash'],
      ),
      TranslationVendorPreset(
        id: 'moonshot',
        name: 'Moonshot（Kimi）',
        endpoint: 'https://api.moonshot.cn/v1/chat/completions',
        defaultModel: 'kimi-k3',
        models: <String>['kimi-k3', 'kimi-k2.6'],
        note: '国际站点为 api.moonshot.ai',
      ),
      TranslationVendorPreset(
        id: 'zhipu',
        name: '智谱 BigModel',
        endpoint: 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
        defaultModel: 'glm-5.2',
        models: <String>['glm-5.2', 'glm-5.3-flash', 'glm-4.7-flashx'],
      ),
      TranslationVendorPreset(
        id: 'zhipu-intl',
        name: '智谱 Z.ai（国际）',
        endpoint: 'https://api.z.ai/api/paas/v4/chat/completions',
        defaultModel: 'glm-5.2',
        models: <String>['glm-5.2', 'glm-5.3-flash'],
      ),
      TranslationVendorPreset(
        id: 'siliconflow',
        name: '硅基流动 SiliconFlow',
        endpoint: 'https://api.siliconflow.cn/v1/chat/completions',
        defaultModel: 'deepseek-ai/DeepSeek-V3.2',
        models: <String>['deepseek-ai/DeepSeek-V3.2', 'qwen/qwen3.8-27b'],
        note: '国际站点为 api.siliconflow.com',
      ),
      TranslationVendorPreset(
        id: 'dashscope',
        name: '阿里百炼（通义）',
        endpoint:
            'https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions',
        defaultModel: 'qwen3.8-max',
        models: <String>['qwen3.8-max', 'qwen3.8-flash', 'qwen-flash'],
        note: '国际站点为 dashscope-intl.aliyuncs.com',
      ),
      TranslationVendorPreset(
        id: 'volcengine',
        name: '火山方舟',
        endpoint: 'https://ark.cn-beijing.volces.com/api/v3/chat/completions',
        note: '模型名要填方舟里的推理接入点 ID（ep-…），不能直接写模型名',
      ),
      TranslationVendorPreset(
        id: 'minimax',
        name: 'MiniMax',
        endpoint: 'https://api.minimaxi.com/v1/chat/completions',
        defaultModel: 'MiniMax-M3',
        models: <String>['MiniMax-M3', 'MiniMax-M2.7-highspeed'],
        note: '国际站点为 api.minimax.io',
      ),
      TranslationVendorPreset(
        id: 'mimo',
        name: '小米 MiMo',
        endpoint: 'https://api.xiaomimimo.com/v1/chat/completions',
        note: '模型名按控制台实际名称填写',
      ),
      TranslationVendorPreset(
        id: 'groq',
        name: 'Groq',
        endpoint: 'https://api.groq.com/openai/v1/chat/completions',
        defaultModel: 'openai/gpt-oss-120b',
        models: <String>['openai/gpt-oss-120b', 'openai/gpt-oss-20b'],
        note: '注意地址里带 /openai 前缀',
      ),
      TranslationVendorPreset(
        id: 'mistral',
        name: 'Mistral',
        endpoint: 'https://api.mistral.ai/v1/chat/completions',
        defaultModel: 'mistral-medium-3-5',
        models: <String>[
          'mistral-medium-3-5',
          'mistral-small-latest',
          'mistral-large-4-0',
        ],
      ),
      TranslationVendorPreset(
        id: 'xai',
        name: 'xAI（Grok）',
        endpoint: 'https://api.x.ai/v1/chat/completions',
        defaultModel: 'grok-4.7',
        models: <String>['grok-4.7', 'grok-4.3'],
      ),
      TranslationVendorPreset(
        id: 'openrouter',
        name: 'OpenRouter',
        endpoint: 'https://openrouter.ai/api/v1/chat/completions',
        defaultModel: 'openai/gpt-6-luna',
        models: <String>[
          'openai/gpt-6-luna',
          'google/gemini-3.8-flash',
          'anthropic/claude-haiku-5-5',
          'qwen/qwen3.8-27b',
        ],
        note: '模型名用「厂商/模型」形式，可一站调多家',
      ),
      TranslationVendorPreset(
        id: 'gemini',
        name: 'Google Gemini',
        endpoint:
            'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        defaultModel: 'gemini-3.6-flash',
        models: <String>[
          'gemini-3.6-flash',
          'gemini-3.5-flash-lite',
          'gemini-3.8-flash',
        ],
        note: '走 Gemini 的 OpenAI 兼容入口（/v1beta/openai）。该家没有 /openai/models，'
            '「获取模型列表」会失败，模型名直接填。',
      ),
    ];

/// 按 id 取预设。
TranslationVendorPreset? translationVendorById(String id) {
  for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// 按 endpoint 反查是哪一家，用于界面回显。
///
/// 只做"去掉末尾斜杠后完全相等"的比较——不做模糊匹配，
/// 免得用户自己改过的地址被误判成某家预设。
TranslationVendorPreset? translationVendorForEndpoint(String endpoint) {
  final String normalized = _normalize(endpoint);
  if (normalized.isEmpty) return null;
  for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
    if (_normalize(preset.endpoint) == normalized) return preset;
  }
  return null;
}

String _normalize(String value) {
  final String trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  return trimmed.endsWith('/')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
}
