import XCTest
@testable import VisionDash

final class DDPAIResponseParserTests: XCTestCase {
    func testParseDeviceInfoWithNestedJSONStringAndDevType() throws {
        let basePayload = #"""
        {
          "errcode": 0,
          "data": "{\"sn\":\"SN123456789\",\"uuid\":\"UUID-9988\",\"macaddr\":\"AA:BB:CC:DD:EE:FF\",\"version\":\"V2.0.1.5\",\"appfunc\":\"N5Dual_Func\",\"hwver\":\"revB\"}"
        }
        """#.data(using: .utf8)!

        let devTypePayload = #"""
        {
          "errcode": 0,
          "data": {
            "devtype": "DDPAI N5 Dual",
            "chip": "Sigmastar"
          }
        }
        """#.data(using: .utf8)!

        let info = try DDPAIResponseParser.parseDeviceInfo(
            baseInfoData: basePayload,
            devTypeData: devTypePayload
        )

        XCTAssertEqual(info.model, "DDPAI N5 Dual")
        XCTAssertEqual(info.serialNumber, "SN123456789")
        XCTAssertEqual(info.uuid, "UUID-9988")
        XCTAssertEqual(info.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(info.firmwareVersion, "V2.0.1.5")
        XCTAssertEqual(info.appFunc, "N5Dual_Func")
        XCTAssertTrue(info.extraFields.contains(where: { $0.key == "hwver" && $0.value == "revB" }))
        XCTAssertTrue(info.extraFields.contains(where: { $0.key == "chip" && $0.value == "Sigmastar" }))
    }

    func testParseStorageFromJSONWithGetStorageInfoAndEMMC() {
        let payload = #"""
        {
          "errcode": 0,
          "data": {
            "sdcapacity": 64000000000,
            "sdspare": 16000000000,
            "ext_emmccapacity": 32000000000,
            "ext_emmcspare": 12000000000,
            "sdbrand": "SanDisk",
            "degreeofwear": "12%",
            "remainlifetimedegree": "88%",
            "totalweartime": "420h"
          }
        }
        """#.data(using: .utf8)!

        let storage = DDPAIResponseParser.parseStorageFromJSON(payload, treatAsKB: false)
        XCTAssertNotNil(storage)
        XCTAssertNil(storage?.warningMessage)
        XCTAssertEqual(storage?.sdBrand, "SanDisk")
        XCTAssertEqual(storage?.wearDegree, "12%")
        XCTAssertEqual(storage?.remainingLifetime, "88%")
        XCTAssertEqual(storage?.volumes.count, 2)

        let sdVolume = storage?.volumes.first(where: { $0.id == "sd" })
        XCTAssertEqual(sdVolume?.totalBytes, 64_000_000_000)
        XCTAssertEqual(sdVolume?.freeBytes, 16_000_000_000)
        XCTAssertEqual(sdVolume?.usedBytes, 48_000_000_000)
        XCTAssertEqual(sdVolume?.usedRatio ?? 0, 0.75, accuracy: 0.0001)

        let emmcVolume = storage?.volumes.first(where: { $0.id == "emmc" })
        XCTAssertEqual(emmcVolume?.totalBytes, 32_000_000_000)
        XCTAssertEqual(emmcVolume?.freeBytes, 12_000_000_000)
        XCTAssertTrue(storage?.rawFields.contains(where: { $0.key == "totalweartime" && $0.value == "420h" }) == true)
    }

    func testParseStorageFromJSONWithBaseInfoKBAndZeroSDWarning() {
        let kbPayload = #"""
        {
          "errcode": 0,
          "data": {
            "sdcapacity": 1024,
            "sdspare": 256,
            "ext_sdcapacity": 2048,
            "ext_sdspare": 512
          }
        }
        """#.data(using: .utf8)!

        let storageKB = DDPAIResponseParser.parseStorageFromJSON(kbPayload, treatAsKB: true)
        XCTAssertEqual(storageKB?.volumes.count, 2)
        XCTAssertEqual(storageKB?.volumes.first(where: { $0.id == "sd" })?.totalBytes, 1024 * 1024)
        XCTAssertEqual(storageKB?.volumes.first(where: { $0.id == "sd" })?.freeBytes, 256 * 1024)
        XCTAssertEqual(storageKB?.volumes.first(where: { $0.id == "ext_sd" })?.totalBytes, 2048 * 1024)

        let emptySDPayload = #"""
        {
          "errcode": 0,
          "data": {
            "sdcapacity": 0,
            "sdspare": 0,
            "ext_emmccapacity": 32000000000,
            "ext_emmcspare": 10000000000
          }
        }
        """#.data(using: .utf8)!

        let warningStorage = DDPAIResponseParser.parseStorageFromJSON(emptySDPayload, treatAsKB: false)
        XCTAssertNotNil(warningStorage?.warningMessage)
        XCTAssertEqual(warningStorage?.volumes.count, 1)
        XCTAssertEqual(warningStorage?.volumes.first?.id, "emmc")
    }

    func testParseStorageFromConfigCGI() {
        let text = """
        OK
        Camera.Menu.SD0.total=64000000000
        Camera.Menu.SD0.free=32000000000
        Camera.Menu.SD0.brand=Samsung
        """

        let storage = DDPAIResponseParser.parseStorageFromConfigCGI(text)
        XCTAssertNotNil(storage)
        XCTAssertEqual(storage?.volumes.count, 1)
        XCTAssertEqual(storage?.volumes.first?.totalBytes, 64_000_000_000)
        XCTAssertEqual(storage?.volumes.first?.freeBytes, 32_000_000_000)
        XCTAssertEqual(storage?.sdBrand, "Samsung")
        XCTAssertEqual(storage?.rawFields.count, 3)
    }

    func testParseVideoListAllPayloadFormatsAndRecordComputations() {
        // 1. Top-level "file" array
        let filePayload = #"""
        {
          "errcode": 0,
          "file": [
            {
              "name": "/SD/Normal/20261224_120000_F.mp4",
              "starttime": 1735041600,
              "endtime": 1735041665
            }
          ]
        }
        """#.data(using: .utf8)!

        let fileVideos = DDPAIResponseParser.parseVideoList(filePayload, channel: .front, category: .normal)
        XCTAssertEqual(fileVideos.count, 1)
        XCTAssertEqual(fileVideos[0].filenameOnly, "20261224_120000_F.mp4")
        XCTAssertEqual(fileVideos[0].durationSeconds, 65)
        XCTAssertEqual(fileVideos[0].formattedDuration, "01:05")
        XCTAssertEqual(
            fileVideos[0].directURL(ip: "193.168.0.1")?.absoluteString,
            "http://193.168.0.1/SD/Normal/20261224_120000_F.mp4"
        )

        // 2. Stringified JSON inside "data"
        let stringifiedDataPayload = #"""
        {
          "errcode": 0,
          "data": "[{\"name\":\"/SD/Event/20261224_121000_R.mp4\",\"starttime\":\"1735042200\",\"endtime\":\"1735042230\"}]"
        }
        """#.data(using: .utf8)!

        let stringifiedVideos = DDPAIResponseParser.parseVideoList(stringifiedDataPayload, channel: .rear, category: .events)
        XCTAssertEqual(stringifiedVideos.count, 1)
        XCTAssertEqual(stringifiedVideos[0].filenameOnly, "20261224_121000_R.mp4")
        XCTAssertEqual(stringifiedVideos[0].durationSeconds, 30)
        XCTAssertEqual(stringifiedVideos[0].formattedDuration, "00:30")
        XCTAssertEqual(stringifiedVideos[0].channel, .rear)
        XCTAssertEqual(stringifiedVideos[0].category, .events)

        // 3. Nested "list" dictionary inside "data"
        let nestedListPayload = #"""
        {
          "errcode": 0,
          "data": {
            "list": [
              {
                "path": "SD/Parking/20261224_130000_P.mp4",
                "starttime": 1735045200,
                "endtime": 1735048861
              }
            ]
          }
        }
        """#.data(using: .utf8)!

        let nestedVideos = DDPAIResponseParser.parseVideoList(nestedListPayload, channel: .front, category: .parking)
        XCTAssertEqual(nestedVideos.count, 1)
        XCTAssertEqual(nestedVideos[0].filenameOnly, "20261224_130000_P.mp4")
        XCTAssertEqual(nestedVideos[0].durationSeconds, 3661)
        XCTAssertEqual(nestedVideos[0].formattedDuration, "1:01:01")
    }

    func testExtractSnapshotPathTopLevelAndNestedData() {
        let topLevel = #"""
        {
          "errcode": 0,
          "path": "/SD/Photo/IMG_0001.jpg"
        }
        """#.data(using: .utf8)!
        XCTAssertEqual(DDPAIResponseParser.extractSnapshotPath(from: topLevel), "/SD/Photo/IMG_0001.jpg")

        let nested = #"""
        {
          "errcode": 0,
          "data": {
            "path": "/SD/Photo/IMG_0002.jpg"
          }
        }
        """#.data(using: .utf8)!
        XCTAssertEqual(DDPAIResponseParser.extractSnapshotPath(from: nested), "/SD/Photo/IMG_0002.jpg")
    }

    func testCandidateDashcamIPsDeduplicationAndOrdering() {
        let wifi = LocalWiFiInterfaceInfo(
            interfaceName: "en0",
            ipAddress: "192.168.50.12",
            netmask: "255.255.255.0",
            gatewayCandidates: ["192.168.50.1", "192.168.50.254", "193.168.0.1"]
        )

        let candidates = NetworkDiscovery.candidateDashcamIPs(
            preferredIP: "192.168.0.1",
            wifiInfo: wifi
        )

        XCTAssertEqual(
            candidates,
            [
                "192.168.0.1",
                "192.168.50.1",
                "192.168.50.254",
                "193.168.0.1",
                "192.168.1.1",
                "192.168.6.254",
                "192.168.42.1"
            ]
        )

        let noWifiCandidates = NetworkDiscovery.candidateDashcamIPs(
            preferredIP: nil,
            wifiInfo: nil
        )
        XCTAssertEqual(
            noWifiCandidates,
            ["193.168.0.1", "192.168.0.1", "192.168.1.1", "192.168.6.254", "192.168.42.1"]
        )
    }

    func testParseGPSStatus() {
        let fixedPayload = #"""
        {
          "errcode": 0,
          "data": {
            "gpsstate": 1,
            "satnum": 11,
            "lat": 48.8566,
            "lon": 2.3522,
            "speed": 54.5
          }
        }
        """#.data(using: .utf8)!

        let fixed = DDPAIResponseParser.parseGPSStatus(from: fixedPayload)
        XCTAssertTrue(fixed.isFixed)
        XCTAssertEqual(fixed.satelliteCount, 11)
        XCTAssertEqual(fixed.latitude ?? 0, 48.8566, accuracy: 0.0001)
        XCTAssertEqual(fixed.longitude ?? 0, 2.3522, accuracy: 0.0001)
        XCTAssertEqual(fixed.speedKmh ?? 0, 54.5, accuracy: 0.01)
        XCTAssertFalse(fixed.rawFields.isEmpty)

        let unfixedPayload = #"""
        {
          "errcode": 0,
          "data": {
            "gpsstate": 0,
            "satellites": 2,
            "lat": 0,
            "lon": 0
          }
        }
        """#.data(using: .utf8)!

        let unfixed = DDPAIResponseParser.parseGPSStatus(from: unfixedPayload)
        XCTAssertFalse(unfixed.isFixed)
        XCTAssertEqual(unfixed.satelliteCount, 2)
        XCTAssertNil(unfixed.latitude)
        XCTAssertNil(unfixed.longitude)
    }

    func testParseGPSTrackContentNMEAAndJSON() {
        let nmeaText = """
        $GNRMC,123519.00,A,4851.3960,N,00221.1320,E,20.0,084.4,241226,003.1,W*6A
        $GNRMC,123520.00,V,0000.0000,N,00000.0000,E,0.0,,241226,,,N*7F
        $GPGGA,123521.00,4042.7680,N,07400.3600,W,1,08,0.9,545.4,M,46.9,M,,*47
        """

        let nmeaPoints = DDPAIResponseParser.parseGPSTrackContent(nmeaText)
        XCTAssertEqual(nmeaPoints.count, 2)
        XCTAssertEqual(nmeaPoints[0].latitude, 48.8566, accuracy: 0.0001)
        XCTAssertEqual(nmeaPoints[0].longitude, 2.3522, accuracy: 0.0001)
        XCTAssertEqual(nmeaPoints[0].speedKmh ?? 0, 20.0 * 1.852, accuracy: 0.01)
        XCTAssertNotNil(nmeaPoints[0].timestamp)

        XCTAssertEqual(nmeaPoints[1].latitude, 40.7128, accuracy: 0.0001)
        XCTAssertEqual(nmeaPoints[1].longitude, -74.0060, accuracy: 0.0001)

        let jsonLinesText = """
        {"lat": 48.8566, "lng": 2.3522, "speed": 42.0, "timestamp": 1735041600}
        {"latitude": 48.8570, "longitude": 2.3530, "speedkmh": 45.5, "time": 1735041605000}
        """

        let jsonPoints = DDPAIResponseParser.parseGPSTrackContent(jsonLinesText)
        XCTAssertEqual(jsonPoints.count, 2)
        XCTAssertEqual(jsonPoints[0].latitude, 48.8566, accuracy: 0.0001)
        XCTAssertEqual(jsonPoints[0].longitude, 2.3522, accuracy: 0.0001)
        XCTAssertEqual(jsonPoints[0].speedKmh ?? 0, 42.0, accuracy: 0.01)
        XCTAssertEqual(jsonPoints[1].latitude, 48.8570, accuracy: 0.0001)
        XCTAssertEqual(jsonPoints[1].longitude, 2.3530, accuracy: 0.0001)
        XCTAssertEqual(jsonPoints[1].speedKmh ?? 0, 45.5, accuracy: 0.01)
    }

    func testParseGeneralSettings() {
        let payload = #"""
        {
          "errcode": 0,
          "data": {
            "mic": 1,
            "osd": "on",
            "speaker": 80,
            "resolution": "3840x2160",
            "custom_option": true
          }
        }
        """#.data(using: .utf8)!

        let settings = DDPAIResponseParser.parseGeneralSettings(from: payload)
        XCTAssertEqual(settings.count, 5)

        let mic = settings.first(where: { $0.key == "mic" })
        XCTAssertEqual(mic?.value, "1")
        XCTAssertEqual(mic?.isBoolean, true)
        XCTAssertEqual(mic?.displayName, "Microphone")

        let osd = settings.first(where: { $0.key == "osd" })
        XCTAssertEqual(osd?.isBoolean, true)

        let speaker = settings.first(where: { $0.key == "speaker" })
        XCTAssertEqual(speaker?.isBoolean, false)
        XCTAssertEqual(speaker?.value, "80")

        let custom = settings.first(where: { $0.key == "custom_option" })
        XCTAssertEqual(custom?.isBoolean, true)
        XCTAssertEqual(custom?.value, "true")
    }

    func testRecordingCategoryEMMC() {
        XCTAssertTrue(RecordingCategory.allCases.contains(.emmc))
        XCTAssertEqual(RecordingCategory.emmc.rawValue, "emmc")
        XCTAssertEqual(RecordingCategory.emmc.label, "eMMC interne")
    }

    func testDiagnosticSecretRedactor() {
        let regularAndEscaped = #"""
        {
          "password": "mySecretPassword",
          "sn": "DDPAI99887766",
          "acSessionId": "sess-abc-123",
          "lat": 48.8566,
          "lon": 2.3522,
          "data": "{\"sn\":\"ESC-SN-001\",\"password\":\"escPass\",\"lat\":45.764,\"lon\":4.8357}"
        }
        Authorization: Basic YWRtaW46MTIzNDU2Nzg5MA==
        """#

        let redacted = DiagnosticSecretRedactor.redact(regularAndEscaped)
        XCTAssertFalse(redacted.contains("mySecretPassword"))
        XCTAssertFalse(redacted.contains("DDPAI99887766"))
        XCTAssertFalse(redacted.contains("sess-abc-123"))
        XCTAssertFalse(redacted.contains("48.8566"))
        XCTAssertFalse(redacted.contains("2.3522"))
        XCTAssertFalse(redacted.contains("ESC-SN-001"))
        XCTAssertFalse(redacted.contains("escPass"))
        XCTAssertFalse(redacted.contains("45.764"))
        XCTAssertFalse(redacted.contains("4.8357"))
        XCTAssertFalse(redacted.contains("YWRtaW46MTIzNDU2Nzg5MA=="))
        XCTAssertTrue(redacted.contains("[REDACTED]"))
        XCTAssertTrue(redacted.contains("Authorization: Basic [REDACTED]"))
    }

    func testExtractSessionIDFromJSONAndSetCookie() {
        let jsonTop = #"{"errcode":0,"acSessionId":"top-session-123"}"#.data(using: .utf8)!
        XCTAssertEqual(
            DDPAIResponseParser.extractSessionID(from: jsonTop, setCookieHeader: nil),
            "top-session-123"
        )

        let jsonNested = #"{"errcode":0,"data":{"acSessionId":"nested-session-456"}}"#.data(using: .utf8)!
        XCTAssertEqual(
            DDPAIResponseParser.extractSessionID(from: jsonNested, setCookieHeader: nil),
            "nested-session-456"
        )

        let emptyData = #"{}"#.data(using: .utf8)!
        XCTAssertEqual(
            DDPAIResponseParser.extractSessionID(
                from: emptyData,
                setCookieHeader: "JSESSIONID=cookie-session-789; Path=/; HttpOnly"
            ),
            "cookie-session-789"
        )
    }

    @MainActor
    func testDashboardViewModelAdvanceToNextSegment() {
        let vm = DashboardViewModel()
        let seg0Record = VideoRecord(
            id: "seg-0",
            name: "/SD/Normal/clip0.mp4",
            startTimestamp: 1735041600,
            endTimestamp: 1735041660,
            rawStart: "1735041600",
            channel: .front,
            category: .normal
        )
        let seg1Record = VideoRecord(
            id: "seg-1",
            name: "/SD/Normal/clip1.mp4",
            startTimestamp: 1735041660,
            endTimestamp: 1735041720,
            rawStart: "1735041660",
            channel: .front,
            category: .normal
        )

        let seg0Start = Date(timeIntervalSince1970: 1735041600)
        let seg0End = Date(timeIntervalSince1970: 1735041660)
        let seg1Start = Date(timeIntervalSince1970: 1735041660)
        let seg1End = Date(timeIntervalSince1970: 1735041720)

        vm.timelineSegments = [
            TimelineSegment(id: "seg-1", record: seg1Record, startDate: seg1Start, endDate: seg1End, category: .normal),
            TimelineSegment(id: "seg-0", record: seg0Record, startDate: seg0Start, endDate: seg0End, category: .normal)
        ]

        vm.playerMode = .playback(record: seg0Record, seekOffset: 12)
        vm.advanceToNextSegment()

        XCTAssertEqual(vm.playerMode, .playback(record: seg1Record, seekOffset: 0))
        XCTAssertEqual(vm.currentPlaybackDate, seg1Start)

        vm.advanceToNextSegment()
        XCTAssertEqual(vm.playerMode, .live)
        XCTAssertNil(vm.currentPlaybackDate)
    }

    // MARK: - v2.2 Real DDPAI N5 Dual v8.0.0.42 Payload Tests

    func testParseEventListRealN5DualFormat() {
        let eventPayload = #"""
        {"data":"{\"event\":[{\"bendtime\":\"1797450126\",\"bstarttime\":\"1797450116\",\"bvideoname\":\"N_20261216194154_002_0010.mp4\",\"bvideosize\":\"10485760\",\"index\":\"0\"}],\"num\":27}","errcode":0}
        """#.data(using: .utf8)!

        let events = DDPAIResponseParser.parseVideoList(eventPayload, channel: .front, category: .events)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].filenameOnly, "N_20261216194154_002_0010.mp4")
        XCTAssertEqual(events[0].startTimestamp, 1797450116)
        XCTAssertEqual(events[0].endTimestamp, 1797450126)
        XCTAssertEqual(events[0].durationSeconds, 10)
        XCTAssertEqual(events[0].fileSizeBytes, 10_485_760)
        XCTAssertNotNil(events[0].formattedFileSize)

        let playbackPayload = #"""
        {"data":"{\"file\":[{\"endtime\":\"1798127011\",\"index\":\"1\",\"name\":\"20261224154231_0060.mp4\",\"size\":170985,\"starttime\":\"1798126951\"}],\"num\":158}","errcode":0}
        """#.data(using: .utf8)!

        let playback = DDPAIResponseParser.parseVideoList(playbackPayload, channel: .front, category: .normal)
        XCTAssertEqual(playback.count, 1)
        XCTAssertEqual(playback[0].filenameOnly, "20261224154231_0060.mp4")
        XCTAssertEqual(playback[0].durationSeconds, 60)
        XCTAssertEqual(playback[0].fileSizeBytes, 170_985)
    }

    func testParseGPSStatusLocateAndStarNum() {
        let payload = #"""
        {"data":"{\"GPSData\":\"$GPGSV,3,1,10,05,40,120,35*70\",\"GPSStatus\":\"Locate\",\"StarNum\":\"10\"}","errcode":0}
        """#.data(using: .utf8)!

        let gps = DDPAIResponseParser.parseGPSStatus(from: payload)
        XCTAssertTrue(gps.isFixed)
        XCTAssertEqual(gps.satelliteCount, 10)
    }

    func testParseCameraLiveStateWithLedStateAndAvCap() {
        let ledPayload = #"""
        {"data":"{\"info\":\"bdebug:0, sceneActive[]: upd:0, storage_err:0, parking:0, normal:1, mute:1, scam_con:0, usb:0, fac:0\"}","errcode":0}
        """#.data(using: .utf8)!

        let avCapPayload = #"""
        {"data":{"aud_pt":"AACLC","aud_samplerate":16000,"bs_bitrat":14336,"bs_frmrate":30,"bs_pixel":"2560x1440","ss_bitrat":2048,"ss_frmrate":30,"ss_pixel":"640x360"},"errcode":0}
        """#.data(using: .utf8)!

        let rearPayload = #"""
        {"data":"{\"state\":0}","errcode":0}
        """#.data(using: .utf8)!

        let radarPayload = #"""
        {"data":"{\"radar_state\":0,\"radar_ver\":\"\"}","errcode":0}
        """#.data(using: .utf8)!

        let state = DDPAIResponseParser.parseCameraLiveState(
            moduleData: nil,
            rearData: rearPayload,
            avCapData: avCapPayload,
            storageData: nil,
            ledStateData: ledPayload,
            radarData: radarPayload
        )

        XCTAssertTrue(state.isRecording)
        XCTAssertEqual(state.micEnabled, false)
        XCTAssertEqual(state.rearCamConnected, false)
        XCTAssertEqual(state.resolution, "2560x1440 @30fps")
        XCTAssertEqual(state.bitRate, "14336 kbps")
        XCTAssertEqual(state.radarState, "Non connecté")
    }

    func testDiagnosticSecretRedactorDoubleEscapedJSON() {
        let doubleEscaped = #"""
        {
          "bodyPreview": "{\n  \"data\" : \"{\\\"password\\\":\\\"myPass123\\\",\\\"sn\\\":\\\"SN998877\\\",\\\"btmacaddr\\\":\\\"11:22:33:44:55:66\\\",\\\"macaddr\\\":\\\"AA:BB:CC:DD:EE:FF\\\",\\\"uuid\\\":\\\"UUID-XYZ-123\\\"}\"\n}"
        }
        Set-Cookie: SessionID=abc123def456; Path=/; HttpOnly
        """#

        let redacted = DiagnosticSecretRedactor.redact(doubleEscaped)
        XCTAssertFalse(redacted.contains("myPass123"))
        XCTAssertFalse(redacted.contains("SN998877"))
        XCTAssertFalse(redacted.contains("11:22:33:44:55:66"))
        XCTAssertFalse(redacted.contains("AA:BB:CC:DD:EE:FF"))
        XCTAssertFalse(redacted.contains("UUID-XYZ-123"))
        XCTAssertFalse(redacted.contains("abc123def456"))
        XCTAssertTrue(redacted.contains("[REDACTED]"))
        XCTAssertTrue(redacted.contains("Set-Cookie: SessionID=***"))
    }

    func testBuildCertificatePayloadJSON() throws {
        let data = try XCTUnwrap(
            DDPAIClient.buildCertificatePayload(
                username: "admin",
                password: "secret",
                uid: "VD1234567890AB",
                level: 0
            )
        )
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(obj["user"] as? String, "admin")
        XCTAssertEqual(obj["password"] as? String, "secret")
        XCTAssertEqual(obj["uid"] as? String, "VD1234567890AB")
        XCTAssertEqual(obj["level"] as? Int, 0)
    }

    func testAuthErrcodeParsingAndDescriptions() {
        XCTAssertEqual(AuthSessionManager.extractErrcode(from: #"{"errcode":0}"#), 0)
        XCTAssertEqual(AuthSessionManager.extractErrcode(from: #"{"errcode":1996488766}"#), 0x7700003e)
        XCTAssertEqual(AuthSessionManager.describeErrcode(0), "Authentifié")
        XCTAssertTrue(AuthSessionManager.describeErrcode(0x7700003c).contains("0x7700003c"))
        XCTAssertTrue(AuthSessionManager.describeErrcode(0x7700003d).contains("0x7700003d"))
        XCTAssertTrue(AuthSessionManager.describeErrcode(0x7700003e).contains("0x7700003e"))
        XCTAssertTrue(AuthSessionManager.describeErrcode(0x77000050).contains("0x77000050"))
    }
}
