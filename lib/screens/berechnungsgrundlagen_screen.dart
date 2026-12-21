import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';

class BerechnungsgrundlagenScreen extends StatelessWidget {
  const BerechnungsgrundlagenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Berechnungen')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.xs,
            AppSpacing.page,
            AppSpacing.xxl,
          ),
          children: const [
            _CalculationCard(
              number: '01',
              icon: Icons.local_gas_station_rounded,
              title: 'Realverbrauch',
              formula: 'Liter ÷ Trip-km × 100',
              example: '58,4 L ÷ 608,8 km × 100 = 9,59 L/100 km',
              description:
                  'Für den Verbrauch pro 100 km zählt die Strecke seit dem letzten Tanken. Bei Teilfüllungen kann der Wert abweichen.',
            ),
            SizedBox(height: AppSpacing.sm),
            _CalculationCard(
              number: '02',
              icon: Icons.speed_rounded,
              title: 'Bordcomputer',
              description:
                  'Zum Vergleich zeigt die App den Verbrauch laut Bordcomputer. In diesen Durchschnitt gehen nur Fahrten mit einem positiven Messwert ein.',
            ),
            SizedBox(height: AppSpacing.sm),
            _CalculationCard(
              number: '03',
              icon: Icons.monitor_heart_outlined,
              title: 'Gewichteter Durchschnitt',
              formula: 'Summe Liter ÷ Summe Trip-km × 100',
              description:
                  'Für den Gesamtwert und für jeden Monat oder jedes Jahr teilt die App die getankte Menge durch die gefahrene Strecke. Längere Fahrten zählen dadurch stärker.',
              callout:
                  'Auch der durchschnittliche Bordcomputerwert wird nach der jeweiligen Tripstrecke gewichtet.',
            ),
            SizedBox(height: AppSpacing.sm),
            _CalculationCard(
              number: '04',
              icon: Icons.euro_rounded,
              title: 'Durchschnittspreis',
              formula: 'Summe Kosten ÷ Summe Liter',
              description:
                  'Für den Preis pro Liter reichen Betrag und Tankmenge. Fehlt bei einem älteren Eintrag der Literpreis, zählt die Tankfüllung trotzdem mit.',
            ),
            SizedBox(height: AppSpacing.sm),
            _CalculationCard(
              number: '05',
              icon: Icons.payments_outlined,
              title: 'Kosten je 100 km',
              formula: 'Summe Kosten ÷ Summe Trip-km × 100',
              description:
                  'Der Wert zeigt die Kraftstoffkosten pro 100 gefahrene Kilometer. Für die Kurve zählt jede Tankfüllung einzeln, für Monate und Jahre jeweils der ganze Zeitraum.',
            ),
            SizedBox(height: AppSpacing.lg),
            StatusBanner(
              title: 'Einträge ohne Statistik',
              message:
                  'Fehlen Strecke, Tankmenge oder Kosten, bleibt der Eintrag im Verlauf. Mit dem Filter „Ohne Statistik“ kannst du solche Einträge finden und ergänzen.',
              icon: Icons.verified_outlined,
            ),
          ],
        ),
      ),
    );
  }
}

class _CalculationCard extends StatelessWidget {
  const _CalculationCard({
    required this.number,
    required this.icon,
    required this.title,
    required this.description,
    this.formula,
    this.example,
    this.callout,
  });

  final String number;
  final IconData icon;
  final String title;
  final String description;
  final String? formula;
  final String? example;
  final String? callout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadii.small),
                ),
                child: Icon(icon, color: scheme.primary, size: 23),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
              Text(
                number,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (formula != null) ...[
            const SizedBox(height: AppSpacing.md),
            _FormulaBox(label: 'FORMEL', value: formula!),
          ],
          if (example != null) ...[
            const SizedBox(height: AppSpacing.xs),
            _FormulaBox(label: 'BEISPIEL', value: example!, isExample: true),
          ],
          if (callout != null) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, color: scheme.secondary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    callout!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _FormulaBox extends StatelessWidget {
  const _FormulaBox({
    required this.label,
    required this.value,
    this.isExample = false,
  });

  final String label;
  final String value;
  final bool isExample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = isExample ? scheme.secondary : scheme.primary;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadii.small),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: accent,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(
            value,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
