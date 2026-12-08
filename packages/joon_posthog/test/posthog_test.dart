import 'package:flutter_test/flutter_test.dart';
import 'package:joon_posthog/joon_posthog.dart';

void main() {
  group('isFreshSignup — 계정 생성 10분 안', () {
    final now = DateTime.utc(2026, 10, 26, 12);
    test('9분 전 생성은 신규', () {
      expect(
        isFreshSignup(now.subtract(const Duration(minutes: 9)), now),
        isTrue,
      );
    });
    test('11분 전 생성은 기존', () {
      expect(
        isFreshSignup(now.subtract(const Duration(minutes: 11)), now),
        isFalse,
      );
    });
    test('생성 시각을 모르면 기존', () => expect(isFreshSignup(null, now), isFalse));
  });

  group('webDistinctIdFrom — Play referrer의 웹 PostHog id', () {
    test('웹 버튼 referrer', () {
      expect(
        webDistinctIdFrom(
          'utm_source=joondev&utm_medium=web&ph=019a2b3c-4d5e-7f00-8a9b-0c1d2e3f4a5b',
        ),
        '019a2b3c-4d5e-7f00-8a9b-0c1d2e3f4a5b',
      );
    });
    test('오가닉 설치는 없음', () {
      expect(
        webDistinctIdFrom('utm_source=google-play&utm_medium=organic'),
        isNull,
      );
    });
    test('id 모양이 아니면 버린다', () {
      expect(webDistinctIdFrom('ph=%3Cscript%3E'), isNull);
      expect(webDistinctIdFrom('ph=${'a' * 65}'), isNull);
      expect(webDistinctIdFrom('ph=%E0%A4%A'), isNull);
    });
  });
}
