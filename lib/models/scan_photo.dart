/// The original app saved at most one photo without recording its type.
enum PhotoKind {
  legacy('Scan'),
  dashboard('Cockpit'),
  receipt('Beleg');

  const PhotoKind(this.label);
  final String label;
}

/// A source selected by the user or a durable copy owned by the logbook.
class ScanPhoto {
  const ScanPhoto(this.kind, this.path);

  final PhotoKind kind;
  final String path;
}
