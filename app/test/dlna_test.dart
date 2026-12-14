import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baha_plus/data/app_diagnostics.dart';
import 'package:baha_plus/data/dlna_cast.dart';
import 'package:baha_plus/data/dlna_renderer.dart';
import 'package:baha_plus/data/native_http_playback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:xml/xml.dart';

import 'native_http_api_test.dart' show HttpFixture;
import 'native_playback_test.dart' show FakeVideo;

class _Television {
  late HttpServer server;
  late Uri location;
  final actions = <String>[];
  String? media, metadata, reject;
  String state = 'STOPPED', time = '00:00:00';
  String control = 'control';
  String? playlist;
  List<int>? rawDeviceXml;
  Completer<void>? holdMedia;
  final mediaReceived = Completer<void>();

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    location = Uri.parse('http://127.0.0.1:${server.port}/device.xml');
    server.listen(_handle);
  }

  Future<DlnaRenderer> describe() => DlnaRenderer.describe(
    location,
    InternetAddress.loopbackIPv4,
    InternetAddress.loopbackIPv4,
  );

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType('text', 'xml', charset: 'utf-8');
    if (request.uri.path == '/device.xml') {
      if (rawDeviceXml case final bytes?) {
        response.add(bytes);
      } else {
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
      }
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
            mediaReceived.complete();
            await holdMedia?.future;
          case 'Play':
            if (Uri.parse(media!).port != server.port) {
              playlist = await http.read(Uri.parse(media!));
            }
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
  TestWidgetsFlutterBinding.ensureInitialized();
  // These tests use a real loopback server in place of a LAN television.
  HttpOverrides.global = null;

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
    expect(
      dlnaLocation(
        Datagram(
          utf8.encode('HTTP/1.0 200 OK\r\nLOCATION: $valid\r\n\r\n'),
          InternetAddress('192.168.1.5'),
          1900,
        ),
      ),
      Uri.parse(valid),
    );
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
    late FakeVideo video;
    final issues = <DlnaIssue>[];

    Future<NativeHttpPlayback> prepare({
      bool ads = false,
      HttpFixture? fixture,
    }) async {
      final session = NativeHttpPlayback(
        document: 'episode',
        videoId: '40190',
        preferredQuality: 360,
        diagnostics: AppDiagnostics.instance,
        api: (fixture ?? HttpFixture(ads: ads)).api(),
        skipAgeConfirmation: true,
        onCastIssue: issues.add,
        onState: (_) {},
      );
      addTearDown(session.close);
      await session.prepare();
      return session;
    }

    setUp(() async {
      video = FakeVideo();
      VideoPlayerPlatform.instance = video;
      issues.clear();
      tv = _Television();
      await tv.start();
    });
    tearDown(() => tv.server.close(force: true));

    test('rejects a description redirecting control to another host', () async {
      tv.control = 'http://192.168.1.2/control';
      await expectLater(tv.describe(), throwsFormatException);
    });

    test(
      'tolerates malformed UTF-8 bytes and rejects lowercase DOCTYPE',
      () async {
        tv.rawDeviceXml = [
          ...utf8.encode('''
            <root xmlns="urn:schemas-upnp-org:device-1-0">
              <URLBase>${tv.location.resolve('/upnp/')}</URLBase>
              <device>
                <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
                <friendlyName>TV </friendlyName>
                <modelDescription>'''),
          0xFF,
          0xFE,
          ...utf8.encode('''</modelDescription>
                <serviceList><service>
                  <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                  <controlURL>control</controlURL>
                </service></serviceList>
              </device>
            </root>'''),
        ];
        final renderer = await tv.describe();
        expect(renderer.name, 'TV');

        tv.rawDeviceXml = utf8.encode(
          '<!doctype root><root xmlns="urn:schemas-upnp-org:device-1-0"/>',
        );
        await expectLater(tv.describe(), throwsFormatException);
      },
    );

    test('advertisements cannot be cast', () async {
      final session = await prepare(ads: true);
      expect(session.isAdvertisement, isTrue);
      await session.castTo(await tv.describe());
      expect(tv.actions, isEmpty);
      expect(video.playing, isNotEmpty);
    });

    test(
      'casts only the current playlist and transfers progress back',
      () async {
        final session = await prepare();
        await session.castTo(await tv.describe());
        expect(session.state.castDevice, '客厅 & TV');
        expect(video.playing, isEmpty);
        expect(tv.time, '00:00:10');
        expect(tv.playlist, contains('#EXTINF:1200'));
        expect(tv.playlist, isNot(contains('akamaized')));
        expect(tv.metadata, isNot(contains('akamaized')));
        final url = Uri.parse(tv.media!);
        expect(
          (await http.get(url.replace(path: '/wrong/0.m3u8'))).statusCode,
          404,
        );
        expect(await session.command('pause', null), isTrue);
        expect(tv.state, 'PAUSED_PLAYBACK');
        expect(await session.command('seek', 115), isTrue);
        expect(tv.time, '00:01:55');
        expect(session.state.position, 115);
        expect(await session.command('play', null), isTrue);
        tv.time = '00:02:03';
        await Future<void>.delayed(const Duration(milliseconds: 1350));
        expect(session.state.position, 123);
        await session.stopCasting();
        expect(session.state.castDevice, isNull);
        expect(video.seeks.last, const Duration(seconds: 123));
        expect(video.playing, isNotEmpty);
        expect(tv.actions.last, 'Stop');
        await expectLater(http.get(url), throwsA(isA<http.ClientException>()));
        expect(issues, isEmpty);
      },
    );

    test(
      'a rejected Play restores local playback and releases the TV',
      () async {
        final session = await prepare();
        tv.reject = 'Play';
        await session.castTo(await tv.describe());
        expect(tv.actions.last, 'Stop');
        expect(session.state.castDevice, isNull);
        expect(video.playing, isNotEmpty);
        expect(issues, [DlnaIssue.connection]);
      },
    );

    test(
      'background pause and final progress use the television clock',
      () async {
        final fixture = HttpFixture(ads: false);
        final session = await prepare(fixture: fixture);
        await session.castTo(await tv.describe());
        await session.command('seek', 385);
        await session.setApplicationActive(false);
        expect(tv.state, 'PAUSED_PLAYBACK');
        await session.setApplicationActive(true);
        expect(session.state.paused, isTrue);
        await session.close();
        expect(tv.state, 'STOPPED');
        final progress = fixture.requests.lastWhere(
          (r) => r.url.path == '/ajax/elapse.php',
        );
        expect(progress.url.queryParameters['time'], '385');
      },
    );

    test(
      'cancelling a pending connection restores the local play state',
      () async {
        final session = await prepare();
        tv.holdMedia = Completer<void>();
        final connecting = session.castTo(await tv.describe());
        await tv.mediaReceived.future;
        expect(video.playing, isEmpty);
        final stopping = session.stopCasting();
        tv.holdMedia!.complete();
        await Future.wait([connecting, stopping]);
        expect(tv.actions, ['SetAVTransportURI', 'Stop']);
        expect(session.state.castDevice, isNull);
        expect(video.playing, isNotEmpty);
        expect(issues, isEmpty);
      },
    );

    test(
      'closing during handoff revokes the relay and prevents late Play',
      () async {
        final session = await prepare();
        tv.holdMedia = Completer<void>();
        final connecting = session.castTo(await tv.describe());
        await tv.mediaReceived.future;
        final closing = session.close();
        tv.holdMedia!.complete();
        await Future.wait([connecting, closing]);
        expect(tv.actions, ['SetAVTransportURI', 'Stop']);
        expect(video.playing, isEmpty);
      },
    );

    test(
      'completing on TV preserves ended state and replays cleanly on play',
      () async {
        final fixture = HttpFixture(ads: false);
        final session = await prepare(fixture: fixture);
        await session.castTo(await tv.describe());
        expect(await session.command('seek', 1195.5), isTrue);
        tv.state = 'STOPPED';
        await Future<void>.delayed(const Duration(milliseconds: 1250));
        expect(session.state.castDevice, isNull);
        expect(session.state.ended, isTrue);
        expect(session.state.paused, isTrue);
        expect(session.state.position, 1200);
        expect(issues, isEmpty);
        expect(await session.command('play', null), isTrue);
        expect(video.seeks.last, Duration.zero);
        expect(session.state.ended, isFalse);
        expect(video.playing, isNotEmpty);
      },
    );

    test(
      'disconnecting after consecutive poll failures skips Stop timeout',
      () async {
        final session = await prepare();
        await session.castTo(await tv.describe());
        tv.actions.clear();
        tv.reject = 'GetTransportInfo';
        await Future<void>.delayed(const Duration(milliseconds: 3500));
        expect(session.state.castDevice, isNull);
        expect(issues, [DlnaIssue.disconnected]);
        expect(tv.actions, isNot(contains('Stop')));
      },
    );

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
