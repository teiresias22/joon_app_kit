import 'dart:async';

import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// '좋은 순간'(저장/생성 성공)에 호출. 긍정 액션이 누적 N회 이상이고 마지막 요청 후
/// 충분한 간격이 지났을 때만 스토어 인앱 리뷰를 요청한다. 스토어 자체 쿼터도 있으므로
/// 과도 노출을 막기 위한 자체 게이트를 둔다(오가닉 설치 레버: 평점/리뷰 ↑).
const int _threshold = 3; // 긍정 액션 누적 N회 후
const int _minIntervalDays = 120; // 마지막 요청 후 최소 간격
const String _countKey = 'review_positive_count_v1';
const String _lastKey = 'review_last_requested_ms_v1';

Future<void> maybeRequestReview() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final count = (prefs.getInt(_countKey) ?? 0) + 1;
    await prefs.setInt(_countKey, count);
    if (count < _threshold) return;

    final last = prefs.getInt(_lastKey) ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - last < _minIntervalDays * 86400000) return;

    final inAppReview = InAppReview.instance;
    if (await inAppReview.isAvailable()) {
      await inAppReview.requestReview();
      await prefs.setInt(_lastKey, now);
      await prefs.setInt(_countKey, 0);
    }
  } catch (_) {
    // 리뷰 요청 실패는 조용히 무시(앱 기능에 영향 없음)
  }
}
