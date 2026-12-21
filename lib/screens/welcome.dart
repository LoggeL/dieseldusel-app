import 'package:flutter/material.dart';

import '../services/legacy_migration.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/liquid.dart';
import '../widgets/motion.dart';

/// Shown once after the logbook of an older version was carried over.
/// Pops true when the user wants to set up the remote backup next.
class WelcomeBackScreen extends StatelessWidget {
  const WelcomeBackScreen({
    super.key,
    required this.report,
    this.offerBackup = false,
  });

  final MigrationReport report;
  final bool offerBackup;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.2;
    final verified = report.outcome == MigrationOutcome.migrated;
    final photos = report.photos == 0
        ? ''
        : report.photos == 1
        ? ' und 1 Foto'
        : ' und ${report.photos} Fotos';
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          LiquidTank(
            level: large ? 1 : 0.62,
            waveHeight: 16,
            color: theme.scaffoldBackgroundColor,
          ),
          SafeArea(
            minimum: const EdgeInsets.all(AppSpacing.xl),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xxl),
                        child: Text(
                          'Willkommen im neuen DieselDusel',
                          style: theme.textTheme.headlineLarge?.copyWith(
                            color: large ? AppColors.onFuel : scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),
                      // Appears once the fuel has risen behind it.
                      Reveal(
                        index: 8,
                        child: DefaultTextStyle(
                          style: theme.textTheme.bodyLarge!.copyWith(
                            color: AppColors.onFuel,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: CountingNumber(
                                  report.entries.toDouble(),
                                  digits: 0,
                                  fromZero: true,
                                  duration: const Duration(milliseconds: 1400),
                                  style: AppNumerals.style(
                                    132,
                                    color: AppColors.onFuel,
                                  ),
                                ),
                              ),
                              Text(
                                report.entries == 1
                                    ? 'Tankstopp$photos übernommen'
                                    : 'Tankstopps$photos übernommen',
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  color: AppColors.onFuel,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                '${formatAppDate(report.firstDate)} bis '
                                '${formatAppDate(report.lastDate)}',
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Text(
                                verified
                                    ? 'Jeder Eintrag ist geprüft und unverändert. Eine Kopie deines alten Fahrtenbuchs bleibt auf dem Gerät.'
                                    : 'Dein Fahrtenbuch ist da. Für die zusätzliche Sicherheitskopie fehlt gerade Speicherplatz, die App versucht es beim nächsten Start erneut.',
                              ),
                              const SizedBox(height: AppSpacing.xl),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.onFuel,
                                    foregroundColor: AppColors.fuelSurface,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Zum Cockpit'),
                                ),
                              ),
                              if (offerBackup)
                                SizedBox(
                                  width: double.infinity,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: AppColors.onFuel,
                                      minimumSize: const Size(48, 52),
                                    ),
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text(
                                      'Remote-Backup einrichten',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
