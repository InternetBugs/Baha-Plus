import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:xml/xml.dart';

const _renderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _transport = 'urn:schemas-upnp-org:service:AVTransport:1';
const _rootDevice = 'upnp:rootdevice';
const _timeout = Duration(seconds: 3);
final _ssdpOk = RegExp(r'^HTTP/1\.[01]\s+200\b');
final _doctype = RegExp(r'<!doctype\b', caseSensitive: false);

bool isDlnaAddress(String address) {
  final ip = InternetAddress.tryParse(address);
  if (ip == null || ip.type != InternetAddressType.IPv4) return false;
  final bytes = ip.rawAddress;
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168) ||
      ip.isLinkLocal;
}

bool _sameDevice(Uri uri, InternetAddress sender) =>
    uri.scheme == 'http' &&
    uri.host == sender.address &&
    uri.userInfo.isEmpty &&
    uri.port > 0 &&
    uri.port <= 65535 &&
    !uri.hasFragment;

@visibleForTesting
Uri? dlnaLocation(Datagram response) {
  if (response.data.length > 8192 || !isDlnaAddress(response.address.address)) {
    return null;
  }
  final lines = const LineSplitter().convert(latin1.decode(response.data));
  if (lines.isEmpty || !_ssdpOk.hasMatch(lines.first)) return null;
  for (final line in lines.skip(1)) {
    final colon = line.indexOf(':');
    if (colon < 0 ||
        line.substring(0, colon).trim().toLowerCase() != 'location') {
      continue;
    }
    final location = Uri.tryParse(line.substring(colon + 1).trim());
    if (location != null && _sameDevice(location, response.address)) {
      return location;
    }
  }
  return null;
}

/// M-SEARCH replies arrive by unicast on the originating socket. A directed
/// search also works on networks where multicast discovery is unavailable.
Future<List<DlnaRenderer>> discoverDlna({String? address}) async {
  if (address != null && !isDlnaAddress(address)) return const [];
  final target = InternetAddress(address ?? '239.255.255.250');
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLinkLocal: true,
  );
  final sockets = <RawDatagramSocket>{};
  final rearmProbes = <void Function()>[];
  final pending = <Uri, Future<DlnaRenderer?>>{};
  final done = Completer<void>();
  Uint8List buildProbe(String host, String service) => ascii.encode(
    'M-SEARCH * HTTP/1.1\r\n'
    'HOST: $host:1900\r\n'
    'MAN: "ssdp:discover"\r\n'
    'MX: 2\r\nST: $service\r\n\r\n',
  );
  final probes = [
    for (final service in [
      _renderer,
      _transport,
      if (address != null) _rootDevice,
    ])
      buildProbe(target.address, service),
    if (address != null)
      for (final service in [_renderer, _transport])
        buildProbe('239.255.255.250', service),
  ];

  // Bind each search to a specific local IP. The interface which received
  // the TV's reply is also the one to advertise in the HLS URLs.
  Future<void> search(InternetAddress local) async {
    final socket = await RawDatagramSocket.bind(local, 0);
    if (address == null) {
      try {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            local.rawAddress,
          ),
        );
        socket.multicastHops = 4;
      } catch (_) {
        // Some virtual or disconnected interfaces reject multicast options.
      }
    }
    sockets.add(socket);
    var nextProbe = 0;
    var closed = false;
    void closeSocket() {
      if (closed) return;
      closed = true;
      sockets.remove(socket);
      socket.close();
    }

    rearmProbes.add(() {
      if (closed || done.isCompleted || nextProbe < probes.length) return;
      nextProbe = 0;
      socket.writeEventsEnabled = true;
    });

    socket.listen((event) {
      if (event == RawSocketEvent.write) {
        if (nextProbe >= probes.length) {
          socket.writeEventsEnabled = false;
          return;
        }
        // A zero-byte send means the socket would block. Retry this probe
        // when it becomes writable again, within the same discovery window.
        if (socket.send(probes[nextProbe], target, 1900) > 0) nextProbe++;
        socket.writeEventsEnabled = nextProbe < probes.length;
        return;
      }
      if (event != RawSocketEvent.read) return;
      while (pending.length < 24) {
        final response = socket.receive();
        if (response == null) break;
        if (address != null && response.address != target) continue;
        final location = dlnaLocation(response);
        if (location == null) continue;
        pending.putIfAbsent(location, () async {
          try {
            final device = await DlnaRenderer.describe(
              location,
              response.address,
              local,
            );
            if (address != null && !done.isCompleted) done.complete();
            return device;
          } catch (_) {
            // An unavailable or malformed device must not hide other TVs.
            return null;
          }
        });
      }
    }, onError: (Object _) => closeSocket(), onDone: closeSocket);
  }

  Timer? retryTimer;
  try {
    for (final interface in interfaces) {
      for (final local in interface.addresses) {
        if (!isDlnaAddress(local.address)) continue;
        try {
          await search(local);
        } on SocketException {
          // A disconnected interface should not interrupt Wi-Fi discovery.
          continue;
        }
      }
    }
    if (sockets.isEmpty) return const [];
    // Wi-Fi multicast packets are frequently dropped under AP power saving;
    // send a second round of probes within the same discovery window.
    retryTimer = Timer(const Duration(milliseconds: 600), () {
      for (final rearm in rearmProbes) {
        rearm();
      }
    });
    await done.future.timeout(
      const Duration(milliseconds: 2400),
      onTimeout: () {},
    );
  } finally {
    retryTimer?.cancel();
    for (final socket in sockets.toList()) {
      socket.close();
    }
    sockets.clear();
  }
  final devices = await Future.wait(pending.values);
  return {
    for (final device in devices.whereType<DlnaRenderer>())
      device._control: device,
  }.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

String _child(XmlElement element, String name) =>
    element.childElements
        .where((e) => e.localName == name)
        .firstOrNull
        ?.innerText
        .trim() ??
    '';

Future<XmlDocument> _request(Uri uri, {String? action, String? body}) async {
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..findProxy = (_) => 'DIRECT';
  try {
    return await (() async {
      final request = await client.openUrl(
        action == null ? 'GET' : 'POST',
        uri,
      );
      request.followRedirects = false;
      if (action != null) {
        final bytes = utf8.encode(body!);
        request.headers
          ..set('Content-Type', 'text/xml; charset="utf-8"')
          ..set('SOAPACTION', '"$_transport#$action"');
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw const HttpException('DLNA request rejected');
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (data.length + chunk.length > 256 * 1024) {
          throw const FormatException('Oversized DLNA response');
        }
        data.add(chunk);
      }
      final text = utf8.decode(data.takeBytes(), allowMalformed: true).trim();
      if (_doctype.hasMatch(text)) {
        throw const FormatException('Unexpected DTD');
      }
      return XmlDocument.parse(text);
    })().timeout(_timeout);
  } finally {
    client.close(force: true);
  }
}

String _timestamp(double seconds) {
  final time = Duration(seconds: seconds.floor());
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.inHours)}:${two(time.inMinutes % 60)}:${two(time.inSeconds % 60)}';
}

double? _seconds(String value) {
  final match = RegExp(
    r'^(\d{1,3}):([0-5]\d):([0-5]\d(?:\.\d+)?)$',
  ).firstMatch(value);
  if (match == null) return null;
  return int.parse(match[1]!) * 3600 +
      int.parse(match[2]!) * 60 +
      double.parse(match[3]!);
}

class DlnaRenderer {
  DlnaRenderer._(this.name, this.address, this.localAddress, this._control);

  final String name;
  final InternetAddress address, localAddress;
  final Uri _control;

  @visibleForTesting
  static Future<DlnaRenderer> describe(
    Uri location,
    InternetAddress sender,
    InternetAddress local,
  ) async {
    if (!_sameDevice(location, sender)) {
      throw const FormatException('Invalid location');
    }
    final result = await _request(location);
    final root = result.rootElement;
    final urlBase = _child(root, 'URLBase');
    final base = urlBase.isEmpty ? location : Uri.parse(urlBase);
    for (final device in root.descendantElements.where(
      (e) => e.localName == 'device',
    )) {
      if (!_child(
        device,
        'deviceType',
      ).startsWith('urn:schemas-upnp-org:device:MediaRenderer:')) {
        continue;
      }
      final services = device.childElements.where(
        (e) => e.localName == 'serviceList',
      );
      for (final service in services.expand((list) => list.childElements)) {
        if (!_child(
          service,
          'serviceType',
        ).startsWith('urn:schemas-upnp-org:service:AVTransport:')) {
          continue;
        }
        final path = _child(service, 'controlURL');
        final control = base.resolve(path);
        if (path.isEmpty || !_sameDevice(control, sender)) continue;
        final name = _child(
          device,
          'friendlyName',
        ).replaceAll(RegExp(r'\s+'), ' ');
        return DlnaRenderer._(
          name.isEmpty || name.length > 128 ? sender.address : name,
          sender,
          local,
          control,
        );
      }
    }
    throw const FormatException('Missing AVTransport');
  }

  Future<XmlElement> _invoke(
    String action, [
    Map<String, String> args = const {},
  ]) async {
    final xml = XmlBuilder();
    xml.element(
      's:Envelope',
      attributes: {
        'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
        's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
      },
      nest: () {
        xml.element(
          's:Body',
          nest: () {
            xml.element(
              'u:$action',
              attributes: {'xmlns:u': _transport},
              nest: () {
                xml.element('InstanceID', nest: '0');
                args.forEach((key, value) => xml.element(key, nest: value));
              },
            );
          },
        );
      },
    );
    final result = await _request(
      _control,
      action: action,
      body: xml.buildDocument().toXmlString(),
    );
    return result.descendantElements.firstWhere(
      (e) => e.localName == '${action}Response',
    );
  }

  Future<void> setMedia(Uri media, String title, double duration) async {
    final metadata = XmlBuilder();
    metadata.element(
      'DIDL-Lite',
      attributes: {
        'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
        'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
        'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
      },
      nest: () {
        metadata.element(
          'item',
          attributes: {'id': '1', 'parentID': '0', 'restricted': '1'},
          nest: () {
            metadata.element('dc:title', nest: title);
            metadata.element('upnp:class', nest: 'object.item.videoItem');
            metadata.element(
              'res',
              attributes: {
                'protocolInfo': 'http-get:*:application/vnd.apple.mpegurl:*',
                'duration': _timestamp(duration),
              },
              nest: media.toString(),
            );
          },
        );
      },
    );
    await _invoke('SetAVTransportURI', {
      'CurrentURI': media.toString(),
      'CurrentURIMetaData': metadata.buildDocument().toXmlString(),
    });
  }

  Future<void> play() => _invoke('Play', {'Speed': '1'});
  Future<void> pause() => _invoke('Pause');
  Future<void> stop() => _invoke('Stop');
  Future<void> seek(double seconds) =>
      _invoke('Seek', {'Unit': 'REL_TIME', 'Target': _timestamp(seconds)});

  Future<String> transportState() async =>
      _child(await _invoke('GetTransportInfo'), 'CurrentTransportState');

  Future<({double? position, String uri})> position() async {
    final info = await _invoke('GetPositionInfo');
    return (
      position: _seconds(_child(info, 'RelTime')),
      uri: _child(info, 'TrackURI'),
    );
  }
}
