import 'package:flutter_test/flutter_test.dart';
import 'package:joon_review_prompt/joon_review_prompt.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('기준 횟수 전에는 세기만 한다', () async {
    SharedPreferences.setMockInitialValues({});
    await maybeRequestReview();
    await maybeRequestReview();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('review_positive_count_v1'), 2);
    expect(prefs.getInt('review_last_requested_ms_v1'), isNull);
  });

  test('간격 안이면 요청하지 않고 횟수만 쌓인다', () async {
    final recent = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'review_positive_count_v1': 5,
      'review_last_requested_ms_v1': recent,
    });
    await maybeRequestReview();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('review_positive_count_v1'), 6);
    expect(prefs.getInt('review_last_requested_ms_v1'), recent);
  });
}
