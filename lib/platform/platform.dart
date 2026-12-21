/// The few things Android and the browser do differently. Everything above
/// this folder is shared, including all code that reads and writes files.
library;

export 'platform_io.dart' if (dart.library.js_interop) 'platform_web.dart';
