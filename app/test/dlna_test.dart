import 'dart:convert';
import 'dart:io';

import 'package:baha_plus/data/dlna_renderer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

class _Television {
  late HttpServer server;
  late Uri location;
  final actions = <String>[];
  String? media, metadata, reject;
  String state = 'STOPPED', time = '00:00:00';
  String control = 'control';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    location = Uri.parse('http://127.0.0.1:${server.port}/device.xml');
    server.listen(_handle);
  }

  Future<DlnaRenderer> describe() =>
      DlnaRenderer.describe(location, InternetAddress.loopbackIPv4);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
    if (request.uri.path == '/device.xml') {
      response.write('''
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <URLBase>${location.resolve('/upnp/')}</URLBase>
          <device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:2</deviceType>
            <friendlyName>客厅 &amp; TV</friendlyName>
            <serviceList><service>
              <serviceType>urn:schemas-upnp-org:service:AVTransport:2</serviceType>
              <controlURL>$control</controlURL>
            </service></serviceList>
          </device>
        </root>''');
    } else {
      expect(request.uri.path, '/upnp/control');
      expect(request.method, 'POST');
      final xml = XmlDocument.parse(await utf8.decoder.bind(request).join());
      final command = xml.rootElement.childElements.single.childElements.single;
      final action = command.localName;
      expect(
        request.headers.value('SOAPACTION'),
        '"urn:schemas-upnp-org:service:AVTransport:1#$action"',
      );
      expect(command.getElement('InstanceID')!.innerText, '0');
      actions.add(action);
      var result = '';
      if (action == reject) {
        response.statusCode = 500;
      } else {
        switch (action) {
          case 'SetAVTransportURI':
            media = command.getElement('CurrentURI')!.innerText;
            metadata = command.getElement('CurrentURIMetaData')!.innerText;
          case 'Play':
            state = 'PLAYING';
          case 'Pause':
            state = 'PAUSED_PLAYBACK';
          case 'Seek':
            expect(command.getElement('Unit')!.innerText, 'REL_TIME');
            time = command.getElement('Target')!.innerText;
          case 'Stop':
            state = 'STOPPED';
          case 'GetTransportInfo':
            result = '<CurrentTransportState>$state</CurrentTransportState>';
          case 'GetPositionInfo':
            result = '<TrackURI>$media</TrackURI><RelTime>$time</RelTime>';
        }
      }
      response.write('''
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body><u:${action}Response xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
            $result
          </u:${action}Response></s:Body>
        </s:Envelope>''');
    }
    await response.close();
  }
}

void main() {
  test('SSDP discovery accepts only local HTTP locations on the sender', () {
    Uri? location(String url, {String sender = '192.168.1.5'}) => dlnaLocation(
      Datagram(
        utf8.encode('HTTP/1.1 200 OK\r\nLoCaTion: $url\r\n\r\n'),
        InternetAddress(sender),
        1900,
      ),
    );
    const valid = 'http://192.168.1.5:49152/root.xml';
    expect(location(valid), Uri.parse(valid));
    expect(location(valid, sender: '192.168.1.6'), isNull);
    expect(location('http://localhost/config'), isNull);
    expect(location('http://example.org@192.168.1.5/device'), isNull);
    expect(location('http://8.8.8.8/', sender: '8.8.8.8'), isNull);
    expect(isDlnaAddress('127.0.0.1'), isFalse);
    expect(isDlnaAddress('172.16.0.5'), isTrue);
    expect(isDlnaAddress('10.0.0.3'), isTrue);
    expect(isDlnaAddress('239.255.255.250'), isFalse);
  });

  group('DLNA television', () {
    late _Television tv;

    setUp(() async {
      tv = _Television();
      await tv.start();
    });
    tearDown(() => tv.server.close(force: true));

    test('rejects a description redirecting control to another host', () async {
      tv.control = 'http://192.168.1.2/control';
      await expectLater(tv.describe(), throwsFormatException);
    });

    test(
      'exchanges escaped DIDL metadata and transport commands over HTTP',
      () async {
        final renderer = await tv.describe();
        expect(renderer.name, '客厅 & TV');
        expect(renderer.localAddress, InternetAddress.loopbackIPv4);
        final uri = tv.location.resolve('/a.m3u8');
        await renderer.setMedia(uri, 'A < B & C', 4500);
        expect(tv.media, uri.toString());
        final metadata = XmlDocument.parse(tv.metadata!);
        expect(
          metadata.findAllElements('dc:title').single.innerText,
          'A < B & C',
        );
        expect(metadata.findAllElements('res').single.innerText, tv.media);
        await renderer.play();
        expect(await renderer.transportState(), 'PLAYING');
        await renderer.seek(3662.5);
        expect(tv.time, '01:01:02');
        tv.time = '01:01:02.500';
        expect((await renderer.position()).position, 3662.5);
        await renderer.pause();
        expect(tv.state, 'PAUSED_PLAYBACK');
        tv.reject = 'Seek';
        await expectLater(renderer.seek(0), throwsA(isA<HttpException>()));
        await renderer.stop();
        expect(tv.state, 'STOPPED');
      },
    );
  });
}
