import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/provider_catalog.dart';

void main() {
  group('内置服务商表', () {
    test('至少覆盖十家第三方服务', () {
      expect(kTranslationVendorPresets.length, greaterThanOrEqualTo(10));
    });

    test('id 唯一', () {
      final Set<String> ids = <String>{};
      for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
        expect(ids.add(preset.id), isTrue, reason: '重复的 id：${preset.id}');
      }
    });

    test('endpoint 都是 https 的 chat completions 地址', () {
      for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
        expect(
          preset.endpoint.startsWith('https://'),
          isTrue,
          reason: '${preset.id} 必须用 https',
        );
        expect(
          preset.endpoint.endsWith('/chat/completions'),
          isTrue,
          reason: '${preset.id} 应以 /chat/completions 结尾',
        );
        expect(
          Uri.tryParse(preset.endpoint)?.host,
          isNotEmpty,
          reason: '${preset.id} 的地址解析不出主机',
        );
      }
    });

    test('默认模型必须在该家的常用模型里', () {
      for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
        if (preset.defaultModel.isEmpty) {
          expect(
            preset.models,
            isEmpty,
            reason: '${preset.id} 没有默认模型时不该列常用模型',
          );
          continue;
        }
        expect(
          preset.models,
          contains(preset.defaultModel),
          reason: '${preset.id} 的默认模型不在常用模型列表里',
        );
      }
    });

    test('不含任何密钥字样', () {
      for (final TranslationVendorPreset preset in kTranslationVendorPresets) {
        final String haystack =
            '${preset.name}${preset.endpoint}${preset.note ?? ''}';
        expect(haystack.contains('sk-'), isFalse, reason: preset.id);
        expect(haystack.contains('api_key'), isFalse, reason: preset.id);
      }
    });

    test('不收录 Anthropic：协议不是 OpenAI Chat Completions', () {
      // 收进来只会让人填好了却调不通，要做需要单独实现 /v1/messages。
      expect(
        kTranslationVendorPresets.any(
          (TranslationVendorPreset preset) =>
              preset.endpoint.contains('anthropic.com'),
        ),
        isFalse,
      );
    });

    test('OpenAI 仍是第一家，且地址与历史默认一致', () {
      expect(kTranslationVendorPresets.first.id, 'openai');
      expect(
        kTranslationVendorPresets.first.endpoint,
        kDefaultTranslationApiEndpoint,
      );
    });
  });

  group('查表', () {
    test('按 id 取', () {
      expect(translationVendorById('deepseek')?.name, 'DeepSeek');
      expect(translationVendorById('nope'), isNull);
    });

    test('按 endpoint 反查，末尾斜杠与空白不影响', () {
      expect(
        translationVendorForEndpoint(
          '  https://api.deepseek.com/v1/chat/completions/  ',
        )?.id,
        'deepseek',
      );
      expect(
        translationVendorForEndpoint('https://api.groq.com/openai/v1/chat/completions')
            ?.id,
        'groq',
      );
    });

    test('自定义地址不会被误判成某家预设', () {
      expect(translationVendorForEndpoint('https://example.com/v1/chat/completions'), isNull);
      expect(translationVendorForEndpoint(''), isNull);
      // 只差一个路径段也不匹配
      expect(translationVendorForEndpoint('https://api.deepseek.com/v1'), isNull);
    });
  });
}
