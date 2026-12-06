import '../models/order_model.dart';
import 'manas_catalog_data.dart';

final List<CatalogProduct> daburBuiltInCatalog =
    manasBuiltInCatalog.where((p) => p.company == 'Dabur').toList();
