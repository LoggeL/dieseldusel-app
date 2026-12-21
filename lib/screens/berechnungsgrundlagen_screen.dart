import 'package:flutter/material.dart';

import '../models/fuel_log_statistics.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';

/// Explains every calculation, with the driver's own totals once there are
/// any.
class BerechnungsgrundlagenScreen extends StatelessWidget {
  const BerechnungsgrundlagenScreen({super.key, this.stats});

  final FuelLogStatistics? stats;

  @override
  Widget build(BuildContext context) {
    final own = stats != null && stats!.validLogCount > 0 ? stats : null;
    final liters = own?.totalLiters ?? 58.4;
    final km = own?.totalKm ?? 608.8;
    final costs = own?.totalCosts ?? 99.8;
    final litersText = '${formatMetric(liters, 1)} L';
    final kmText = '${formatMetric(km, 1)} km';
    final costsText = '${formatMetric(costs, 2)} €';
    return Scaffold(
      appBar: AppBar(title: const Text('Berechnungen')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.xs,
                AppSpacing.page,
                AppSpacing.xxl,
              ),
              children: [
                Text(
                  own == null
                      ? 'Die Beispiele zeigen eine einzelne Tankfüllung.'
                      : 'Die Beispiele rechnen mit allen deinen vollständigen Tankstopps.',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                _Calculation(
                  title: 'Verbrauch',
                  top: litersText,
                  bottom: kmText,
                  factor: '× 100',
                  result: formatMetric(liters / km * 100, 2),
                  unit: 'L/100 km',
                  description:
                      'Liter geteilt durch die Strecke seit dem letzten Tanken. '
                      'Für einen Zeitraum teilt die App alle Liter durch alle Kilometer, '
                      'lange Fahrten zählen dadurch stärker. Bei Teilfüllungen kann ein einzelner Wert abweichen.',
                ),
                const SizedBox(height: AppSpacing.sm),
                _Calculation(
                  title: 'Literpreis',
                  top: costsText,
                  bottom: litersText,
                  result: formatMetric(costs / liters, 3),
                  unit: '€/L',
                  description:
                      'Gezahlter Betrag geteilt durch die Tankmenge. '
                      'Fehlt bei einem älteren Eintrag der Literpreis, zählt die Füllung trotzdem mit.',
                ),
                const SizedBox(height: AppSpacing.sm),
                _Calculation(
                  title: 'Kosten je 100 km',
                  top: costsText,
                  bottom: kmText,
                  factor: '× 100',
                  result: formatMetric(costs / km * 100, 2),
                  unit: '€',
                  description:
                      'Nur Kraftstoff, keine Werkstatt oder Versicherung.',
                ),
                const SizedBox(height: AppSpacing.xxl),
                const _Rule(
                  title: 'Bordcomputer',
                  text:
                      'Verglichen werden nur Tankstopps, zu denen du den Wert des Bordcomputers eingetragen hast. '
                      'Beide Seiten beziehen sich also auf dieselben Kilometer.',
                ),
                const _Rule(
                  title: 'Vergleich mit davor',
                  text:
                      'Ein laufendes Jahr vergleicht die App mit demselben Abschnitt des Vorjahres. '
                      'Deckt dein Fahrtenbuch diesen Abschnitt nicht ab, entfällt der Vergleich.',
                ),
                const _Rule(
                  title: 'Bestwerte',
                  text:
                      'Einträge, die bei Menge, Strecke, Verbrauch oder Preis weit außerhalb deiner üblichen Werte liegen, werden kein Bestwert. '
                      'In Summen und Durchschnitten zählen sie mit. '
                      'Als sparsamste Fahrt gilt nur, wo du mindestens halb so viel getankt hast wie sonst.',
                ),
                const _Rule(
                  title: 'Unvollständige Einträge',
                  text:
                      'Fehlen Strecke, Tankmenge oder Kosten, bleibt der Eintrag im Verlauf und zählt nicht in der Statistik.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Calculation extends StatelessWidget {
  const _Calculation({
    required this.title,
    required this.top,
    required this.bottom,
    required this.result,
    required this.unit,
    required this.description,
    this.factor,
  });

  final String title;
  final String top;
  final String bottom;
  final String? factor;
  final String result;
  final String unit;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final term = AppNumerals.style(24, color: scheme.onSurface, height: 1.2);
    final sign = theme.textTheme.titleMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: AppSpacing.md),
          Semantics(
            label:
                '$top geteilt durch $bottom${factor == null ? '' : ' mal 100'} gleich $result $unit',
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                spacing: AppSpacing.sm,
                children: [
                  IntrinsicWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(top, textAlign: TextAlign.center, style: term),
                        Container(
                          height: 2,
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          color: scheme.onSurfaceVariant,
                        ),
                        Text(bottom, textAlign: TextAlign.center, style: term),
                      ],
                    ),
                  ),
                  if (factor != null) Text(factor!, style: sign),
                  Text('=', style: sign),
                  Text(
                    result,
                    style: AppNumerals.style(44, color: scheme.primary),
                  ),
                  Text(unit, style: sign),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
