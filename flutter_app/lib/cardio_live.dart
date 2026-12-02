import 'dart:io';

import 'package:flutter/services.dart';

import 'models.dart';
import 'store.dart';

abstract class CardioLive {
  Stream<Json> get actions;
  Future<bool> publish(Json state, {bool start = false});
  Future<void> clear();
}

class PhoneCardioLive implements CardioLive {
  static const events = EventChannel('com.example.myroutine/cardio_actions');
  bool get mobile => Platform.isAndroid || Platform.isIOS;
  @override
  Stream<Json> get actions => mobile
      ? events.receiveBroadcastStream().map(
          (e) => Map<String, dynamic>.from(e as Map),
        )
      : const Stream.empty();
  @override
  Future<bool> publish(Json state, {bool start = false}) async {
    if (!mobile) return true;
    return await RoutineStore.channel.invokeMethod<bool>('cardioLive', {
          ...state,
          'start': start,
        }) ??
        false;
  }

  @override
  Future<void> clear() async {
    if (mobile) await RoutineStore.channel.invokeMethod('clearCardioLive');
  }
}
