import 'dart:async';
import 'dart:io';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:voyager/app/providers.dart';
import 'package:voyager/core/widgets/glass_button.dart';
import 'package:voyager/core/widgets/labeled_text_field.dart';
import 'package:voyager/core/widgets/weather_icon.dart';
import 'package:voyager/domain/models/settings_models.dart';
import 'package:voyager/features/settings/settings_reveal.dart';
import 'package:voyager/features/shell/reveal_request.dart';

class WeatherLocationTile extends ConsumerStatefulWidget {
  const WeatherLocationTile({super.key, required this.settings});

  final AppSettings settings;

  @override
  ConsumerState<WeatherLocationTile> createState() =>
      _WeatherLocationTileState();
}

class _WeatherLocationTileState extends ConsumerState<WeatherLocationTile> {
  late final TextEditingController _controller;
  final _focusNode = FocusNode();
  var _saving = false;
  String? _error;

  /// What was saved, when it may not be the place the user typed.
  String? _note;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.settings.weatherLocationLabel,
    );
    if (ref.read(revealWeatherLocationRequestProvider)) _reveal();
  }

  /// Answers the forecast sheet's "Open Settings": scrolls the tile into view
  /// and puts the caret in the City field.
  void _reveal() => revealSettingsSection(
    context,
    clearRequest: () =>
        ref.read(revealWeatherLocationRequestProvider.notifier).state = false,
    onShown: _focusNode.requestFocus,
  );

  @override
  void didUpdateWidget(covariant WeatherLocationTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.weatherLocationLabel !=
        widget.settings.weatherLocationLabel) {
      _controller.text = widget.settings.weatherLocationLabel ?? '';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _saveLocation() async {
    final query = _controller.text.trim();
    if (query.isEmpty) {
      setState(() => _error = 'Enter a city, such as Chicago, US');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
      _note = null;
    });

    try {
      final saved = await ref.read(weatherServiceProvider).saveLocation(query);
      if (!mounted) return;
      if (!saved.asTyped) {
        _note =
            "Saved as ${saved.label}. If that's the wrong place, add its "
            'country code, such as Waterloo, Ontario, CA.';
      }
      ref.invalidate(settingsProvider);
      ref.invalidate(currentWeatherProvider);
    } catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _describe(Object error) => switch (error) {
    FirebaseException(
      code: 'unavailable' || 'deadline-exceeded' || 'network-request-failed',
    ) ||
    SocketException() ||
    http.ClientException() ||
    TimeoutException() =>
      "Couldn't reach the weather service. Check your connection and try "
          'again.',
    // Its own text carries the plugin's code and, on Android, a stack trace.
    FirebaseFunctionsException(:final message?) => message,
    _ => '$error'.replaceFirst('Exception: ', ''),
  };

  String? _lastUpdatedLabel() {
    final fetchedAt = widget.settings.weatherFetchedAt;
    if (fetchedAt == null) return null;
    return 'Updated ${DateFormat.MMMd().add_jm().format(fetchedAt.toLocal())}';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(revealWeatherLocationRequestProvider, (_, next) {
      if (next) _reveal();
    });
    final lastUpdated = _lastUpdatedLabel();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                widget.settings.hasWeatherLocation
                    ? WeatherIcon(widget.settings.weatherIcon, size: 28)
                    : const WeatherLocationUnsetIcon(size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Weather location',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LabeledTextField(
              label: 'City (e.g. Chicago, US)',
              controller: _controller,
              focusNode: _focusNode,
              onSubmitted: (_) => _saveLocation(),
            ),
            if (lastUpdated != null) ...[
              const SizedBox(height: 8),
              Text(lastUpdated, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
            if (_note != null) ...[
              const SizedBox(height: 8),
              Text(_note!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: GlassButton(
                onPressed: _saving ? null : _saveLocation,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save location'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Weather data provided by OpenWeather',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}
