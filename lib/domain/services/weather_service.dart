import 'dart:convert';

// ignore_for_file: prefer_initializing_formals
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/domain/models/weather_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/domain/repositories/weather_api_client.dart';
import 'package:voyager/domain/services/country_codes.dart';
import 'package:voyager/domain/services/weather_forecast_merge.dart';

class WeatherService {
  WeatherService({
    required SettingsRepository settingsRepository,
    required SyncRepository syncRepository,
    required WeatherApiClient weatherApiClient,
    required String deviceId,
    this.mergeForecastLocally = false,
  }) : _settingsRepository = settingsRepository,
       _syncRepository = syncRepository,
       _weatherApiClient = weatherApiClient,
       _deviceId = deviceId;

  static const refreshInterval = Duration(minutes: 15);
  static const _lockDuration = Duration(minutes: 2);

  final SettingsRepository _settingsRepository;
  final SyncRepository _syncRepository;
  final WeatherApiClient _weatherApiClient;
  final String _deviceId;
  final bool mergeForecastLocally;

  // Callers that arrive while a fetch is running join it. The Firestore lock
  // can't dedupe them: this device already holds it, so every re-claim
  // succeeds, and the cache stays stale until the first fetch lands — launch
  // used to fire ~10 refreshes in parallel.
  Future<WeatherSnapshot?>? _refreshInFlight;
  Future<WeatherForecast?>? _forecastInFlight;

  // Fetches on this device holding the shared weather lock. A device can
  // claim it again while it holds it, so the current conditions and the
  // forecast both hold it at once; the first to finish released it while the
  // other was still fetching, and another device could claim it meanwhile.
  int _lockHolds = 0;

  int get _timeZoneOffsetMinutes => DateTime.now().timeZoneOffset.inMinutes;

  Future<WeatherSnapshot?> refreshIfNeeded({bool force = false}) {
    final inFlight = _refreshInFlight;
    if (!force && inFlight != null) return inFlight;
    late final Future<WeatherSnapshot?> future;
    future = _refresh(force: force).whenComplete(() {
      if (identical(_refreshInFlight, future)) _refreshInFlight = null;
    });
    return _refreshInFlight = future;
  }

  Future<WeatherSnapshot?> _refresh({required bool force}) async {
    final settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return null;

    var snapshot = _snapshotFromSettings(settings);
    final remote = await _syncRepository.getCurrentWeather();
    if (remote != null && remote.isNewerThan(snapshot)) {
      snapshot = remote;
      await _persistCache(remote);
    }

    final now = DateTime.now().toUtc();
    if (!force &&
        snapshot != null &&
        now.difference(snapshot.fetchedAt) < refreshInterval) {
      return snapshot;
    }

    final lat = settings.weatherLat!;
    final lon = settings.weatherLon!;
    final lock = WeatherFetchLock(
      deviceId: _deviceId,
      lockedAt: now,
      expiresAt: now.add(_lockDuration),
    );
    final claimed = await _syncRepository.claimWeatherFetchLock(lock);
    if (!claimed) {
      final latest = await _syncRepository.getCurrentWeather();
      if (latest != null) {
        await _persistCache(latest);
        return latest;
      }
      return snapshot;
    }

    _lockHolds++;
    try {
      final refreshed = await _weatherApiClient.refreshWeather(
        lat: lat,
        lon: lon,
        deviceId: _deviceId,
        locationLabel: settings.weatherLocationLabel,
      );
      await _persistCache(refreshed);
      return refreshed;
    } finally {
      await _releaseLockHold();
    }
  }

  /// Saves the place [query] names, and returns the label it was saved under.
  /// `asTyped` is false when that label lacks a region the user typed, so the
  /// place may not be the one they meant.
  Future<({String label, bool asTyped})> saveLocation(String query) async {
    final geocoded = await _geocode(query);
    final settings = await _settingsRepository.getSettings();
    final now = DateTime.now().toUtc();
    await _settingsRepository.saveSettings(
      settings.copyWith(
        weatherLocationLabel: geocoded.label,
        weatherLat: geocoded.lat,
        weatherLon: geocoded.lon,
        weatherLocationUpdatedAt: now,
        clearWeatherIcon: true,
        clearWeatherFetchedAt: true,
        clearWeatherConditionCode: true,
        clearWeatherTempC: true,
        clearWeatherForecastJson: true,
      ),
    );
    await _syncRepository.upsertRemoteSettings({
      'weatherLocationLabel': geocoded.label,
      'weatherLat': geocoded.lat,
      'weatherLon': geocoded.lon,
      'weatherLocationUpdatedAt': now.toIso8601String(),
    });
    await refreshIfNeeded(force: true);
    await fetchForecastIfNeeded(force: true, resetArchive: true);
    return (label: geocoded.label, asTyped: _isAsTyped(query, geocoded.label));
  }

  /// Countries whose states or provinces people write without the country.
  static const _regionCountries = ['CA', 'US', 'GB', 'AU'];

  /// OpenWeather ignores a region given without a country: "Waterloo,
  /// Ontario" finds Waterloo, Iowa (BUG-776). With the country it finds that
  /// region's city or nothing, so "City, Region" is asked again in each of
  /// [_regionCountries] when the first answer dropped the region.
  Future<({double lat, double lon, String label})> _geocode(
    String query,
  ) async {
    final first = await _weatherApiClient.geocode(query);
    if (_isAsTyped(query, first.label) || query.split(',').length != 2) {
      return first;
    }
    final retries = await Future.wait([
      for (final country in _regionCountries)
        _weatherApiClient
            .geocode('$query, $country')
            .then<({double lat, double lon, String label})?>((r) => r)
            // Not found there, which is the answer for most of them.
            .catchError((Object _) => null),
    ]);
    return retries.nonNulls
            .where((r) => _isAsTyped(query, r.label))
            .firstOrNull ??
        first;
  }

  /// Whether [label] has every region typed after the city in [query]. Two
  /// letters are a country code, which OpenWeather does honour. [label] ends in
  /// one, so a country typed by name is looked for by its code.
  static bool _isAsTyped(String query, String label) {
    List<String> regions(String place) => [
      for (final part in place.split(',').skip(1)) part.trim().toLowerCase(),
    ];
    final found = regions(label);
    return regions(query).every(
      (r) =>
          r.length <= 2 ||
          found.contains(r) ||
          (found.isNotEmpty && found.last == countryCode(r)),
    );
  }

  /// Applies a newer weather location from Firestore settings, if present.
  Future<void> syncLocationFromRemote() async {
    final remote = await _syncRepository.getRemoteSettings();
    if (remote == null) return;

    final local = await _settingsRepository.getSettings();
    final merged = mergeWeatherLocationFromRemote(remote, local);
    if (identical(merged, local)) return;

    await _settingsRepository.saveSettings(
      merged,
      // The location isn't a synced setting, so this save can only look like
      // one when it overwrote a concurrent `pullSettings` with [local]'s stale
      // copy — and pushing that would revert the pull on every device.
      recordLocalActivity: false,
    );
  }

  /// Pulls merged forecast archive from Firestore into local SQLite cache.
  Future<void> syncForecastFromRemote() async {
    final settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return;

    try {
      final remote = await _syncRepository.getStoredForecast();
      if (remote == null) return;

      final local = readCachedForecast(settings);
      if (local == null || remote.fetchedAt.isAfter(local.fetchedAt)) {
        await _persistForecast(remote);
      }
    } catch (_) {
      // Ignore malformed or unreadable remote forecast archives.
    }
  }

  /// Local-only check: true when cached weather is missing or older than [refreshInterval].
  Future<bool> isCacheStale() async {
    final settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return false;
    final snapshot = _snapshotFromSettings(settings);
    if (snapshot == null) return true;
    final age = DateTime.now().toUtc().difference(snapshot.fetchedAt);
    return age >= refreshInterval;
  }

  Future<bool> isForecastCacheStale() async {
    final settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return false;
    final forecast = readCachedForecast(settings);
    if (forecast == null) return true;
    final age = DateTime.now().toUtc().difference(forecast.fetchedAt);
    return age >= refreshInterval;
  }

  WeatherSnapshot? readCachedSnapshot(AppSettings settings) {
    return _snapshotFromSettings(settings);
  }

  Future<WeatherForecast?> fetchForecastIfNeeded({
    bool force = false,
    bool resetArchive = false,
  }) {
    final inFlight = _forecastInFlight;
    if (!force && inFlight != null) return inFlight;
    late final Future<WeatherForecast?> future;
    future = _fetchForecast(force: force, resetArchive: resetArchive)
        .whenComplete(() {
          if (identical(_forecastInFlight, future)) _forecastInFlight = null;
        });
    return _forecastInFlight = future;
  }

  Future<WeatherForecast?> _fetchForecast({
    required bool force,
    required bool resetArchive,
  }) async {
    var settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return null;

    await syncForecastFromRemote();
    settings = await _settingsRepository.getSettings();

    // Drop any calendar days that rolled into the past since the last fetch.
    if (await pruneCachedForecastIfNeeded()) {
      settings = await _settingsRepository.getSettings();
    }

    var forecast = _readCachedForecastRaw(settings);
    var now = DateTime.now().toUtc();
    if (!force &&
        forecast != null &&
        now.difference(forecast.fetchedAt) < refreshInterval) {
      return prunePastForecast(forecast);
    }
    if (force) {
      return _fetchForecastFromApi(settings, forecast, now, resetArchive);
    }

    // The same lock as the current conditions: without it, a device whose
    // refresh lost the claim went straight on to fetch the forecast while the
    // winner was still fetching it too.
    final claimed = await _syncRepository.claimWeatherFetchLock(
      WeatherFetchLock(
        deviceId: _deviceId,
        lockedAt: now,
        expiresAt: now.add(_lockDuration),
      ),
    );
    if (!claimed) return forecast == null ? null : prunePastForecast(forecast);
    _lockHolds++;
    try {
      // Another device may have fetched it while this one waited for the lock.
      await syncForecastFromRemote();
      settings = await _settingsRepository.getSettings();
      forecast = _readCachedForecastRaw(settings);
      now = DateTime.now().toUtc();
      if (forecast != null &&
          now.difference(forecast.fetchedAt) < refreshInterval) {
        return prunePastForecast(forecast);
      }
      return await _fetchForecastFromApi(settings, forecast, now, resetArchive);
    } finally {
      await _releaseLockHold();
    }
  }

  Future<void> _releaseLockHold() async {
    if (--_lockHolds > 0) return;
    await _syncRepository.releaseWeatherFetchLock(_deviceId);
  }

  Future<WeatherForecast> _fetchForecastFromApi(
    AppSettings settings,
    WeatherForecast? forecast,
    DateTime now,
    bool resetArchive,
  ) async {
    final apiForecast = await _weatherApiClient.refreshForecast(
      lat: settings.weatherLat!,
      lon: settings.weatherLon!,
      locationLabel: settings.weatherLocationLabel,
      timeZoneOffsetMinutes: _timeZoneOffsetMinutes,
      resetArchive: resetArchive,
    );

    final merged = mergeForecastLocally
        ? WeatherForecast(
            fetchedAt: apiForecast.fetchedAt,
            locationLabel: apiForecast.locationLabel,
            periods: mergeForecastArchive(
              existingPeriods: resetArchive
                  ? const []
                  : (forecast?.periods ?? const []),
              apiPeriods: apiForecast.periods,
              timeZoneOffsetMinutes: _timeZoneOffsetMinutes,
              nowUtc: now,
              resetArchive: resetArchive,
            ),
          )
        : apiForecast;

    final pruned = prunePastForecast(merged);
    await _persistForecast(pruned);
    return pruned;
  }

  /// Removes past-calendar-day buckets from the cached forecast when midnight
  /// has passed. Returns true when the cache was updated.
  Future<bool> pruneCachedForecastIfNeeded() async {
    final settings = await _settingsRepository.getSettings();
    if (!settings.hasWeatherLocation) return false;

    final forecast = _readCachedForecastRaw(settings);
    if (forecast == null) return false;

    final pruned = prunePastForecast(forecast);
    if (pruned.periods.length == forecast.periods.length) return false;

    await _persistForecast(pruned);
    return true;
  }

  WeatherForecast? readCachedForecast(AppSettings settings) {
    final forecast = _readCachedForecastRaw(settings);
    if (forecast == null) return null;
    return prunePastForecast(forecast);
  }

  WeatherForecast? _readCachedForecastRaw(AppSettings settings) {
    final raw = settings.weatherForecastJson;
    if (raw == null || raw.isEmpty) return null;
    try {
      return WeatherForecast.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  WeatherSnapshot? _snapshotFromSettings(AppSettings settings) {
    if (settings.weatherIcon == null ||
        settings.weatherFetchedAt == null ||
        settings.weatherLat == null ||
        settings.weatherLon == null) {
      return null;
    }
    return WeatherSnapshot(
      icon: settings.weatherIcon!,
      conditionCode: settings.weatherConditionCode ?? 800,
      tempC: settings.weatherTempC,
      fetchedAt: settings.weatherFetchedAt!,
      locationLabel: settings.weatherLocationLabel,
      lat: settings.weatherLat!,
      lon: settings.weatherLon!,
    );
  }

  /// Writes the weather fields onto the settings row *as it stands now*.
  ///
  /// Deliberately re-reads rather than editing the snapshot the caller took
  /// before its network round-trip. `saveSettings` writes the whole row, so
  /// persisting a copy of a snapshot taken seconds ago reverts every field the
  /// user changed in the meantime — and worse, `saveSettings` then notices a
  /// synced field differs, bumps the clock, and pushes the revert to Firestore
  /// as an authoritative new preference. Changing the accent colour while a
  /// weather refresh was in flight — which happens on launch and every minute
  /// after — used to snap it back on every device.
  ///
  /// [recordLocalActivity] is false because these fields are a device-local
  /// cache: they must not move the last-write-wins clock at all.
  Future<void> _persistCache(WeatherSnapshot snapshot) async {
    final current = await _settingsRepository.getSettings();
    await _settingsRepository.saveSettings(
      current.copyWith(
        weatherIcon: snapshot.icon,
        weatherFetchedAt: snapshot.fetchedAt,
        weatherConditionCode: snapshot.conditionCode,
        weatherTempC: snapshot.tempC,
        weatherLocationLabel:
            snapshot.locationLabel ?? current.weatherLocationLabel,
        weatherLat: snapshot.lat,
        weatherLon: snapshot.lon,
      ),
      recordLocalActivity: false,
    );
  }

  /// See [_persistCache] for why this re-reads instead of using the snapshot
  /// the caller was holding.
  Future<void> _persistForecast(WeatherForecast forecast) async {
    final pruned = prunePastForecast(forecast);
    final current = await _settingsRepository.getSettings();
    await _settingsRepository.saveSettings(
      current.copyWith(weatherForecastJson: jsonEncode(pruned.toJson())),
      recordLocalActivity: false,
    );
  }
}
