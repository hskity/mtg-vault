class CacheEntry {
  const CacheEntry(this.body, this.expiresAt);
  final String body;
  final DateTime expiresAt;
}

abstract interface class ApiCache {
  Future<CacheEntry?> readCache(String key);
  Future<void> writeCache(String key, CacheEntry entry);
}
