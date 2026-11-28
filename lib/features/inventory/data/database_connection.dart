import 'package:drift/drift.dart';

import 'database_connection_native.dart'
    if (dart.library.js_interop) 'database_connection_web.dart';

QueryExecutor openDatabaseConnection() => openPlatformDatabaseConnection();
