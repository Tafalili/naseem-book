import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// Thin wrapper over the Meta Pixel (`fbq`) loaded in web/index.html.
/// Every call is a no-op when the pixel is absent or blocked.
abstract final class MetaPixel {
  static void _fbq(String method, String event, [Map<String, Object?>? params]) {
    try {
      final fbq = (web.window as JSObject).getProperty<JSAny?>('fbq'.toJS);
      if (fbq == null || fbq.isUndefinedOrNull) return;
      final f = fbq as JSFunction;
      if (params == null) {
        f.callAsFunction(null, method.toJS, event.toJS);
      } else {
        f.callAsFunction(null, method.toJS, event.toJS, params.jsify());
      }
    } catch (_) {}
  }

  static void pageView() => _fbq('track', 'PageView');

  static void purchase({required num value, int items = 1}) =>
      _fbq('track', 'Purchase', {'value': value, 'currency': 'IQD', 'num_items': items});

  static void initiateCheckout() => _fbq('track', 'InitiateCheckout', {'currency': 'IQD'});
}
