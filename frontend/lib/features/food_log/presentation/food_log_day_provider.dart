import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/food_log_repository.dart';
import '../domain/food_log.dart';

typedef FoodLogDayRequest = ({DateTime date, int lifetime});

final foodLogDayProvider = FutureProvider.autoDispose
    .family<FoodLogDay, FoodLogDayRequest>((ref, request) {
      final token = CancelToken();
      ref.onDispose(token.cancel);
      return ref
          .watch(foodLogRepositoryProvider)
          .loadDay(
            request.date,
            lifetime: request.lifetime,
            cancelToken: token,
          );
    }, retry: (_, _) => null);
