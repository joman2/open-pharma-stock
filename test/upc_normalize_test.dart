import 'package:flutter_test/flutter_test.dart';
import 'package:open_pharma_stock/core/gs1/scan_normalizer.dart';

void main() {
  test('UPC-A and its DataMatrix are the same product', () {
    const dataMatrix =
        '01003006524392281126060017280531101851KY\u001d7121542342';
    final upc = normalizeScan('300652439228');
    final ean = normalizeScan('0300652439228');
    final dm = normalizeScan(dataMatrix);
    expect(upc.productCode, '00300652439228');
    expect(upc.codeType, CodeType.gtin);
    expect(ean.productCode, upc.productCode);
    expect(dm.productCode, upc.productCode);
    expect(foreignNhrnCountry(dataMatrix), 'Espanha');
  });

  test('12 or 14 digits with a wrong check digit stay as they are', () {
    expect(normalizeScan('300652439227').codeType, CodeType.raw);
    expect(normalizeScan('00300652439228').productCode, '00300652439228');
    expect(normalizeScan('00300652439229').codeType, CodeType.raw);
  });
}
