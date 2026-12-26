// Entry point of the admin panel, loaded on demand (deferred import) so the
// storefront bundle stays small.
import 'package:material_ui/material_ui.dart';

import 'admin_broadcast_page.dart';
import 'admin_followup_page.dart';
import 'admin_messages_page.dart';
import 'admin_order_page.dart';
import 'admin_orders_page.dart';
import 'admin_products_page.dart';
import 'admin_settings_page.dart';
import 'admin_shell.dart';
import 'template_editor_page.dart';

Widget adminPage(String location, {String? orderId, String? contactId}) {
  final Widget child;
  if (orderId != null) {
    child = AdminOrderPage(id: orderId);
  } else if (location == AdminRoutes.broadcast) {
    child = const AdminBroadcastPage();
  } else if (location == AdminRoutes.followup) {
    child = const AdminFollowupPage();
  } else if (location.startsWith(AdminRoutes.messages)) {
    child = AdminMessagesPage(contactId: contactId);
  } else if (location.startsWith(AdminRoutes.products)) {
    child = const AdminProductsPage();
  } else if (location.startsWith(AdminRoutes.templates)) {
    child = const TemplateEditorPage();
  } else if (location.startsWith(AdminRoutes.settings)) {
    child = const AdminSettingsPage();
  } else {
    child = const AdminOrdersPage();
  }
  return AdminShell(location: location, child: child);
}
