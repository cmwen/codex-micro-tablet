/// Independent USD account balance supplied by Agent Deck's /api/credits.
class OpenRouterCredits {
  const OpenRouterCredits({
    required this.status,
    this.remaining,
    this.updatedAt,
  });

  factory OpenRouterCredits.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final remaining = json['remaining'];
    final updatedAt = json['updated_at'];
    if (json['currency'] != 'USD' ||
        !const {
          'connected',
          'stale',
          'not_configured',
          'needs_management_key',
          'invalid_key',
          'unavailable',
        }.contains(status) ||
        (remaining != null && (remaining is! num || !remaining.isFinite)) ||
        (updatedAt != null &&
            (updatedAt is! int ||
                updatedAt < 0 ||
                updatedAt > 8640000000000000)) ||
        (const {'connected', 'stale'}.contains(status) &&
            (remaining == null || updatedAt == null))) {
      throw const FormatException('Invalid OpenRouter credit balance.');
    }
    return OpenRouterCredits(
      status: status as String,
      remaining: remaining as num?,
      updatedAt: updatedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(updatedAt as int, isUtc: true),
    );
  }

  final String status;
  final num? remaining;
  final DateTime? updatedAt;

  bool isStale(DateTime now) {
    final age = updatedAt == null ? null : now.difference(updatedAt!);
    return remaining != null &&
        (status == 'stale' ||
            age == null ||
            age < const Duration(seconds: -5) ||
            age > const Duration(minutes: 2));
  }
}
