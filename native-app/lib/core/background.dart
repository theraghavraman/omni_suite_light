import 'dart:async';
import 'dart:isolate';

/// Runs [fn] on another CPU core. Called from a top-level function so the
/// closure sent to the new isolate holds only [fn] and [arg], never a
/// widget's state.
Future<R> inBackground<Q, R>(FutureOr<R> Function(Q) fn, Q arg) => Isolate.run(() => fn(arg));
