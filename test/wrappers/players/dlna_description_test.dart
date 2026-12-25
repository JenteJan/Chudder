import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/upnp_xml.dart';

void main() {
  Future<DlnaRenderer?> describe(String Function(int port) xml, {Encoding encoding = utf8}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    server.listen((request) async {
      request.response.add(encoding.encode(xml(server.port)));
      await request.response.close();
    });
    try {
      return await DlnaDiscovery.describe('http://127.0.0.1:${server.port}/dev/desc.xml', client);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  }

  String device({String name = 'TV', String base = '', String control = '/avt', String prefix = ''}) =>
      '''
<root>$base<device><friendlyName>$name</friendlyName><UDN>uuid:1</UDN><serviceList>
<${prefix}service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>$control</controlURL></${prefix}service>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL><SCPDURL>/rc.xml</SCPDURL></service>
</serviceList></device></root>''';

  test('a name reads as it was meant', () async {
    expect((await describe((_) => device(name: 'Tom &amp; Kim&apos;s TV')))?.name, "Tom & Kim's TV");
    expect((await describe((_) => device(name: '')))?.name, '127.0.0.1');
  });

  test('a name in another encoding does not hide the TV', () async {
    expect((await describe((_) => device(name: 'Télé'), encoding: latin1))?.name, startsWith('T'));
  });

  test('control addresses follow the description, or its URLBase', () async {
    final relative = await describe((_) => device(control: 'avt/control'));
    expect(relative?.avTransportControlUrl.path, '/dev/avt/control');
    final based = await describe(
      (port) => device(base: '<URLBase>http://127.0.0.1:$port/up/</URLBase>', control: 'avt'),
    );
    expect(based?.avTransportControlUrl.path, '/up/avt');
    expect(based?.renderingControlDescriptionUrl?.path, '/rc.xml');
  });

  test('a description cannot point the app at another machine', () async {
    final elsewhere = await describe((_) => device(control: 'http://10.0.0.1/admin'));
    expect(elsewhere?.avTransportControlUrl.host, '127.0.0.1');
  });

  test('prefixes, attributes and CDATA are read', () async {
    expect(await describe((_) => device(prefix: 'd:')), isNotNull);
    expect(upnpTag('<a:Vol dt:dt="ui2">12</a:Vol>', 'Vol'), '12');
    expect(upnpTag('<n><![CDATA[A & B]]></n>', 'n'), 'A & B');
    expect(upnpTag('<Volumes>9</Volumes>', 'Volume'), isNull);
    expect(unescapeXml('&amp;lt; &#233; &#xe9;'), '&lt; é é');
  });

  for (final half in [false, true]) {
    test('a device that ${half ? 'stops halfway its answer' : 'never answers'} does not hold up the scan', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final open = <Socket>[];
      server.listen((socket) {
        open.add(socket);
        socket.listen((_) {
          if (half) socket.write('HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n<root>');
        }, onError: (_) {});
      });
      final client = HttpClient();
      final asked = DlnaDiscovery.describe('http://127.0.0.1:${server.port}/dev/desc.xml', client);
      expect(await asked.timeout(DlnaDiscovery.answerLimit * 2), isNull);
      client.close(force: true);
      for (final socket in open) {
        socket.destroy();
      }
      await server.close();
    });
  }
}
