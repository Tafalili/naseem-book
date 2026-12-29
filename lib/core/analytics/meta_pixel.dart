import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

/// Thin wrapper over the Meta Pixel (`fbq`) loaded in web/index.html.
/// Every call is a no-op when the pixel is absent or blocked.
abstract final class MetaPixel {
  static void _fbq(String method, String event, [Map<String, Object?>? params, Map<String, Object?>? options]) {
    try {
      final fbq = (web.window as JSObject).getProperty<JSAny?>('fbq'.toJS);
      if (fbq == null || fbq.isUndefinedOrNull) return;
      final f = fbq as JSFunction;
      if (params == null) {
        f.callAsFunction(null, method.toJS, event.toJS);
      } else if (options != null) {
        f.callAsFunction(null, method.toJS, event.toJS, params.jsify(), options.jsify());
      } else {
        f.callAsFunction(null, method.toJS, event.toJS, params.jsify());
      }
    } catch (_) {}
  }

  static void pageView() => _fbq('track', 'PageView');

  /// [orderCode] is the shared event id: the server-side Conversions API Purchase
  /// (meta-purchase function) uses the same id so Meta counts the order once.
  static void purchase({required num value, required String orderCode, int items = 1}) => _fbq(
      'track', 'Purchase', {'value': value, 'currency': 'IQD', 'num_items': items}, {'eventID': orderCode});

  static void initiateCheckout({required num value, int items = 1}) =>
      _fbq('track', 'InitiateCheckout', {'value': value, 'currency': 'IQD', 'num_items': items});

  /// Conversions API: asks the meta-purchase Edge Function to report the order from the
  /// server, so it counts even when the browser blocks the pixel. Never throws.
  static Future<void> serverPurchase(String orderCode) async {
    try {
      String? cookie(String name) {
        for (final c in web.document.cookie.split(';')) {
          final i = c.indexOf('=');
          if (i > 0 && c.substring(0, i).trim() == name) return c.substring(i + 1).trim();
        }
        return null;
      }

      await Supabase.instance.client.functions.invoke('meta-purchase', body: {
        'order_code': orderCode,
        'fbp': cookie('_fbp'),
        'fbc': cookie('_fbc'),
        'url': web.window.location.href,
      });
    } catch (_) {}
  }
}
