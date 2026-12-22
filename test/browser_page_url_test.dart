import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/models.dart';

void main() {
  Drama drama({String pageUrl = '', String sourceId = '', String id = 'x:1'}) =>
      Drama(
        id: id,
        source: 'x',
        title: 't',
        pageUrl: pageUrl,
        sourceId: sourceId,
      );

  test('优先 drama.pageUrl', () {
    expect(
      browserPageUrl(drama(pageUrl: 'https://a.example/v/1')),
      'https://a.example/v/1',
    );
  });

  test('章节 videoUrl 兜底，跳过流地址', () {
    final episodes = [
      Episode({'videoUrl': 'https://cdn.example/a.m3u8'}, 1),
      Episode({'videoUrl': 'https://a.example/watch/2'}, 2),
    ];
    expect(browserPageUrl(drama(), episodes), 'https://a.example/watch/2');
  });

  test('无可用地址返回空', () {
    expect(browserPageUrl(drama()), '');
    expect(browserPageUrl(drama(pageUrl: 'guipian-play://x')), '');
  });
}
