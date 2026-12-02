import 'package:flutter/services.dart';

import 'store.dart';

abstract class CardioSteps {
  Future<bool> start();
  Future<int?> read();
  Future<int?> stop();
}

class PhoneCardioSteps implements CardioSteps {
  Future<T?> _invoke<T>(String method) async {
    try {
      return await RoutineStore.channel.invokeMethod<T>(method);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> start() async =>
      await _invoke<bool>('startCardioSteps') ?? false;

  @override
  Future<int?> read() =>
      _invoke<int>('readCardioSteps')
          .timeout(const Duration(seconds: 3), onTimeout: () => null);

  @override
  Future<int?> stop() =>
      _invoke<int>('stopCardioSteps')
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
}
