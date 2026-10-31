import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:vsasr_app/src/update/update_checker.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.response);

  http.Response response;
  Uri? uri;
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls++;
    uri = request.url;
    return http.StreamedResponse(
      Stream<List<int>>.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
    );
  }
}

http.Response _json(Object body, {int statusCode = 200}) => http.Response(
  jsonEncode(body),
  statusCode,
  headers: <String, String>{'content-type': 'application/json'},
);

void main() {
  group('AppVersion', () {
    test('解析常见写法', () {
      expect(AppVersion.tryParse('1.7.5')?.label, '1.7.5');
      expect(AppVersion.tryParse(' v2.0.0 ')?.label, '2.0.0');
      expect(AppVersion.tryParse('1.7.5+12')?.build, 12);
      expect(AppVersion.tryParse('1.7.5-beta.1')?.label, '1.7.5');
      expect(AppVersion.tryParse('1.7')?.label, '1.7.0');
    });

    test('解析不出来时返回 null', () {
      expect(AppVersion.tryParse(''), isNull);
      expect(AppVersion.tryParse('abc'), isNull);
      expect(AppVersion.tryParse('1.x.3'), isNull);
      expect(AppVersion.tryParse('1.2.3.4.5'), isNull);
    });

    test('比较按 主 > 次 > 修订 > 构建号', () {
      expect(
        AppVersion.tryParse('1.10.0')!.compareTo(AppVersion.tryParse('1.9.9')!),
        greaterThan(0),
      );
      expect(
        AppVersion.tryParse('1.7.5')!.compareTo(AppVersion.tryParse('1.7.5')!),
        0,
      );
      expect(
        AppVersion.tryParse('1.7.5+12')!
            .compareTo(AppVersion.tryParse('1.7.5+11')!),
        greaterThan(0),
      );
      expect(AppVersion.tryParse('2.0.0')! > AppVersion.tryParse('1.99.99')!, isTrue);
    });
  });

  group('parseReleaseManifest', () {
    test('认自家格式', () {
      final AppRelease? release = parseReleaseManifest(<String, Object?>{
        'version': '1.8.0',
        'url': 'https://example.com/download',
        'notes': '修了三点',
      });
      expect(release?.version.label, '1.8.0');
      expect(release?.downloadUrl, 'https://example.com/download');
      expect(release?.notes, '修了三点');
    });

    test('也认 GitHub Releases 的字段名', () {
      final AppRelease? release = parseReleaseManifest(<String, Object?>{
        'tag_name': 'v2.1.0',
        'html_url': 'https://github.com/x/y/releases/tag/v2.1.0',
        'body': 'changelog',
      });
      expect(release?.version.label, '2.1.0');
      expect(release?.notes, 'changelog');
    });

    test('GitHub 形状优先取资产直链，而不是 API 端点', () {
      final AppRelease? release = parseReleaseManifest(<String, Object?>{
        'tag_name': 'v2.1.0',
        'url': 'https://api.github.com/repos/x/y/releases/12345',
        'html_url': 'https://github.com/x/y/releases/tag/v2.1.0',
        'assets': <Object?>[
          <String, Object?>{
            'name': 'VoiceSmallASR-2.1.0.zip',
            'browser_download_url':
                'https://objects.githubusercontent.com/x/y-2.1.0.zip',
          },
        ],
      });
      expect(
        release?.downloadUrl,
        'https://objects.githubusercontent.com/x/y-2.1.0.zip',
      );
    });

    test('资产里没有直链时按清单原有顺序退回', () {
      final AppRelease? release = parseReleaseManifest(<String, Object?>{
        'tag_name': 'v2.1.0',
        'url': 'https://api.github.com/repos/x/y/releases/12345',
        'html_url': 'https://github.com/x/y/releases/tag/v2.1.0',
        'assets': <Object?>[
          <String, Object?>{'name': 'x.zip'},
        ],
      });
      // 拿不到 browser_download_url 就只能听清单的（自家格式的地址也走 url）。
      expect(
        release?.downloadUrl,
        'https://api.github.com/repos/x/y/releases/12345',
      );

      // assets 不是列表时解析不能崩。
      expect(
        parseReleaseManifest(<String, Object?>{
          'tag_name': 'v2.1.0',
          'assets': 'nope',
          'html_url': 'https://github.com/x/y/releases/tag/v2.1.0',
        })?.downloadUrl,
        'https://github.com/x/y/releases/tag/v2.1.0',
      );
    });

    test('缺字段或版本非法时返回 null', () {
      expect(parseReleaseManifest(<String, Object?>{}), isNull);
      expect(
        parseReleaseManifest(<String, Object?>{'version': 'nope', 'url': 'u'}),
        isNull,
      );
      expect(
        parseReleaseManifest(<String, Object?>{'version': '1.0.0', 'url': ' '}),
        isNull,
      );
      expect(parseReleaseManifest('not a map'), isNull);
    });
  });

  group('UpdateChecker', () {
    final AppVersion current = AppVersion.tryParse('1.7.5')!;

    test('清单版本更新时返回可更新', () async {
      final _FakeClient client = _FakeClient(
        _json(<String, Object?>{
          'version': '1.8.0',
          'url': 'https://example.com/dl',
        }),
      );
      final UpdateChecker checker = UpdateChecker(
        manifestUrl: 'https://example.com/version.json',
        currentVersion: current,
        client: client,
      );

      final UpdateCheckResult result = await checker.check();
      expect(client.uri.toString(), 'https://example.com/version.json');
      expect(result, isA<UpdateAvailable>());
      final UpdateAvailable available = result as UpdateAvailable;
      expect(available.release.version.label, '1.8.0');
      expect(available.current.label, '1.7.5');
    });

    test('同版本或更低版本视为最新', () async {
      for (final String version in <String>['1.7.5', '1.7.4', 'v1.0.0']) {
        final _FakeClient client = _FakeClient(
          _json(<String, Object?>{
            'version': version,
            'url': 'https://example.com/dl',
          }),
        );
        final UpdateCheckResult result = await UpdateChecker(
          manifestUrl: 'https://example.com/version.json',
          currentVersion: current,
          client: client,
        ).check();
        expect(result, isA<UpdateUpToDate>(), reason: version);
      }
    });

    test('HTTP 错误、坏 JSON、缺字段都返回失败而不是抛异常', () async {
      final List<http.Response> responses = <http.Response>[
        http.Response('boom', 500),
        http.Response('{ not json', 200),
        _json(<String, Object?>{'version': '9.9.9'}),
      ];
      for (final http.Response response in responses) {
        final UpdateCheckResult result = await UpdateChecker(
          manifestUrl: 'https://example.com/version.json',
          currentVersion: current,
          client: _FakeClient(response),
        ).check();
        expect(result, isA<UpdateCheckFailed>());
      }
    });

    test('没配地址或地址非法时不发请求', () async {
      final _FakeClient client = _FakeClient(_json(<String, Object?>{}));
      expect(
        await UpdateChecker(
          manifestUrl: '   ',
          currentVersion: current,
          client: client,
        ).check(),
        isA<UpdateCheckFailed>(),
      );
      expect(
        await UpdateChecker(
          manifestUrl: 'ftp://example.com/v.json',
          currentVersion: current,
          client: client,
        ).check(),
        isA<UpdateCheckFailed>(),
      );
      expect(client.calls, 0);
    });
  });
}
