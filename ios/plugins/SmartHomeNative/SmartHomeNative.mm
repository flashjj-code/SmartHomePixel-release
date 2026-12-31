#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <ARKit/ARKit.h>
#import <RoomPlan/RoomPlan.h>
#import "SmartHomeNative-Swift.h"

#include "core/config/engine.h"
#include "core/io/json.h"
#include "core/object/class_db.h"
#include "core/os/memory.h"

static NSString *ns_string(const String &value) {
	return [NSString stringWithUTF8String:value.utf8().get_data()] ?: @"";
}

static Variant godot_value(id value) {
	NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:nullptr];
	if (!data) {
		return Variant();
	}
	return JSON::parse_string(String::utf8((const char *)data.bytes, data.length));
}

static void on_main(dispatch_block_t call) {
	if (NSThread.isMainThread) {
		call();
	} else {
		dispatch_sync(dispatch_get_main_queue(), call);
	}
}

class RoomPlanBridge : public Object {
	GDCLASS(RoomPlanBridge, Object);
	SHRoomPlanBridge *bridge = nil;

	Dictionary unavailable(int code = 1001) {
		Dictionary result;
		result["code"] = code;
		result["supported"] = false;
		return result;
	}

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("check_capability"), &RoomPlanBridge::check_capability);
		ClassDB::bind_method(D_METHOD("start_room_scan", "home_id", "room_id", "share_ar_session"), &RoomPlanBridge::start_room_scan);
		ClassDB::bind_method(D_METHOD("pause_and_abort_room"), &RoomPlanBridge::pause_and_abort_room);
		ClassDB::bind_method(D_METHOD("finish_room_scan"), &RoomPlanBridge::finish_room_scan);
		ClassDB::bind_method(D_METHOD("build_merged_structure", "room_ids"), &RoomPlanBridge::build_merged_structure);
		ClassDB::bind_method(D_METHOD("set_scan_overlay", "title", "message", "primary", "enabled", "secondary"), &RoomPlanBridge::set_scan_overlay);
		ClassDB::bind_method(D_METHOD("get_diagnostics"), &RoomPlanBridge::get_diagnostics);
		ClassDB::bind_method(D_METHOD("debug_scan", "command", "value"), &RoomPlanBridge::debug_scan);
		ADD_SIGNAL(MethodInfo("overlay_action", PropertyInfo(Variant::STRING, "action")));
		ADD_SIGNAL(MethodInfo("scan_hint", PropertyInfo(Variant::STRING, "room_id"), PropertyInfo(Variant::INT, "hint")));
		ADD_SIGNAL(MethodInfo("scan_stage_changed", PropertyInfo(Variant::STRING, "room_id"),
				PropertyInfo(Variant::INT, "stage_code"), PropertyInfo(Variant::INT, "wall_count"),
				PropertyInfo(Variant::INT, "opening_count"), PropertyInfo(Variant::BOOL, "closed")));
		ADD_SIGNAL(MethodInfo("scan_interrupted", PropertyInfo(Variant::STRING, "room_id"),
				PropertyInfo(Variant::INT, "reason_code")));
		ADD_SIGNAL(MethodInfo("room_exported", PropertyInfo(Variant::STRING, "room_id"),
				PropertyInfo(Variant::STRING, "cm_json_path"), PropertyInfo(Variant::STRING, "video_mp4_path")));
		ADD_SIGNAL(MethodInfo("capability_changed", PropertyInfo(Variant::INT, "code")));
	}

public:
	RoomPlanBridge() {
		if (@available(iOS 16.0, *)) {
			on_main(^{
				this->bridge = [SHRoomPlanBridge new];
				this->bridge.event = ^(NSString *signal, NSArray *payload) {
					String name = String::utf8(signal.UTF8String);
					Array args = godot_value(payload);
					if (name == "scan_stage_changed") {
						this->emit_signal(name, args[0], (int)args[1], (int)args[2], (int)args[3], args[4]);
					} else if (name == "overlay_action") {
						this->emit_signal(name, args[0]);
					} else if (name == "scan_interrupted" || name == "scan_hint") {
						this->emit_signal(name, args[0], (int)args[1]);
					} else if (name == "room_exported") {
						this->emit_signal(name, args[0], args[1], args[2]);
					} else {
						this->emit_signal(name, (int)args[0]);
					}
				};
			});
		}
	}

	~RoomPlanBridge() {
		if (@available(iOS 16.0, *)) {
			on_main(^{
				this->bridge.event = nil;
				[this->bridge pauseAndAbortRoom];
				this->bridge = nil;
			});
		}
	}

	Dictionary check_capability() {
		if (@available(iOS 16.0, *)) {
			__block NSDictionary *result;
			on_main(^{ result = [this->bridge checkCapability]; });
			return godot_value(result);
		}
		return unavailable();
	}

	int start_room_scan(const String &home_id, const String &room_id, bool share) {
		if (@available(iOS 16.0, *)) {
			__block NSInteger result;
			on_main(^{ result = [this->bridge startRoomScan:ns_string(home_id) room:ns_string(room_id) share:share]; });
			return result;
		}
		return 1001;
	}

	int pause_and_abort_room() {
		if (@available(iOS 16.0, *)) {
			__block NSInteger result;
			on_main(^{ result = [this->bridge pauseAndAbortRoom]; });
			return result;
		}
		return 1001;
	}

	Dictionary finish_room_scan() {
		if (@available(iOS 16.0, *)) {
			__block NSDictionary *result;
			on_main(^{ result = [this->bridge finishRoomScan]; });
			return godot_value(result);
		}
		return unavailable();
	}

	void set_scan_overlay(const String &title, const String &message, const String &primary, bool enabled, const String &secondary) {
		if (@available(iOS 16.0, *)) {
			on_main(^{ [this->bridge setScanOverlay:ns_string(title) message:ns_string(message) primary:ns_string(primary) enabled:enabled secondary:ns_string(secondary)]; });
		}
	}

	Dictionary get_diagnostics() {
		if (@available(iOS 16.0, *)) {
			__block NSDictionary *result;
			on_main(^{ result = [this->bridge scanDiagnostics]; });
			return godot_value(result);
		}
		return Dictionary();
	}

	Dictionary debug_scan(const String &command, int value) {
		if (@available(iOS 16.0, *)) {
			__block NSDictionary *result;
			on_main(^{ result = [this->bridge debugScan:ns_string(command) value:value]; });
			return godot_value(result);
		}
		return Dictionary();
	}

	Dictionary build_merged_structure(const Array &room_ids) {
		if (@available(iOS 16.0, *)) {
			NSMutableArray<NSString *> *ids = [NSMutableArray array];
			for (int i = 0; i < room_ids.size(); ++i) {
				[ids addObject:ns_string(room_ids[i])];
			}
			__block NSDictionary *result;
			on_main(^{ result = [this->bridge buildMergedStructure:ids]; });
			return godot_value(result);
		}
		return unavailable(1004);
	}
};

class KeychainBridge : public Object {
	GDCLASS(KeychainBridge, Object);
	SHKeychainBridge *bridge = [SHKeychainBridge new];

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("set_secret", "service", "account", "value_utf8"), &KeychainBridge::set_secret);
		ClassDB::bind_method(D_METHOD("get_secret", "service", "account"), &KeychainBridge::get_secret);
		ClassDB::bind_method(D_METHOD("delete_secret", "service", "account"), &KeychainBridge::delete_secret);
	}

public:
	int set_secret(const String &service, const String &account, const String &value) {
		return [bridge setSecret:ns_string(service) account:ns_string(account) value:ns_string(value)];
	}

	Dictionary get_secret(const String &service, const String &account) {
		return godot_value([bridge getSecret:ns_string(service) account:ns_string(account)]);
	}

	int delete_secret(const String &service, const String &account) {
		return [bridge deleteSecret:ns_string(service) account:ns_string(account)];
	}
};

class BonjourBridge : public Object {
	GDCLASS(BonjourBridge, Object);
	SHBonjourBridge *bridge = nil;

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("start_browse", "service_type"), &BonjourBridge::start_browse);
		ClassDB::bind_method(D_METHOD("stop_browse"), &BonjourBridge::stop_browse);
		ClassDB::bind_method(D_METHOD("resolve_peer", "peer_id"), &BonjourBridge::resolve_peer);
		ADD_SIGNAL(MethodInfo("peer_found", PropertyInfo(Variant::STRING, "peer_id"),
				PropertyInfo(Variant::STRING, "name"), PropertyInfo(Variant::STRING, "host"),
				PropertyInfo(Variant::INT, "port"), PropertyInfo(Variant::DICTIONARY, "txt_dict")));
		ADD_SIGNAL(MethodInfo("peer_lost", PropertyInfo(Variant::STRING, "peer_id")));
		ADD_SIGNAL(MethodInfo("local_net_denied", PropertyInfo(Variant::INT, "err_code")));
		ADD_SIGNAL(MethodInfo("peer_resolve_failed", PropertyInfo(Variant::STRING, "peer_id"),
				PropertyInfo(Variant::INT, "err_code")));
	}

public:
	BonjourBridge() {
		on_main(^{
			this->bridge = [SHBonjourBridge new];
			this->bridge.event = ^(NSString *signal, NSArray *payload) {
				String name = String::utf8(signal.UTF8String);
				Array args = godot_value(payload);
				if (name == "peer_found") {
					this->emit_signal(name, args[0], args[1], args[2], (int)args[3], args[4]);
				} else if (name == "peer_resolve_failed") {
					this->emit_signal(name, args[0], (int)args[1]);
				} else if (name == "local_net_denied") {
					this->emit_signal(name, (int)args[0]);
				} else {
					this->emit_signal(name, args[0]);
				}
			};
		});
	}

	~BonjourBridge() {
		on_main(^{
			this->bridge.event = nil;
			[this->bridge stopBrowse];
			this->bridge = nil;
		});
	}

	int start_browse(const String &type) {
		__block NSInteger result;
		on_main(^{ result = [this->bridge startBrowse:ns_string(type)]; });
		return result;
	}

	void stop_browse() {
		on_main(^{ [this->bridge stopBrowse]; });
	}

	int resolve_peer(const String &id) {
		__block NSInteger result;
		on_main(^{ result = [this->bridge resolvePeer:ns_string(id)]; });
		return result;
	}
};

class QRScannerBridge : public Object {
	GDCLASS(QRScannerBridge, Object);
	SHQRScannerBridge *bridge = nil;

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("start_scan"), &QRScannerBridge::start_scan);
		ClassDB::bind_method(D_METHOD("stop_scan"), &QRScannerBridge::stop_scan);
		ClassDB::bind_method(D_METHOD("scan_image", "path"), &QRScannerBridge::scan_image);
		ADD_SIGNAL(MethodInfo("qr_scanned", PropertyInfo(Variant::STRING, "payload")));
		ADD_SIGNAL(MethodInfo("qr_cancelled"));
		ADD_SIGNAL(MethodInfo("qr_denied", PropertyInfo(Variant::INT, "code")));
		ADD_SIGNAL(MethodInfo("qr_error", PropertyInfo(Variant::INT, "code")));
	}

public:
	QRScannerBridge() {
		on_main(^{
			this->bridge = [SHQRScannerBridge new];
			this->bridge.event = ^(NSString *signal, NSArray *payload) {
				String name = String::utf8(signal.UTF8String);
				if (name == "qr_scanned") {
					this->emit_signal(name, String::utf8([(NSString *)payload[0] UTF8String]));
				} else if (name == "qr_cancelled") {
					this->emit_signal(name);
				} else {
					this->emit_signal(name, (int)[(NSNumber *)payload[0] integerValue]);
				}
			};
		});
	}

	~QRScannerBridge() {
		on_main(^{
			this->bridge.event = nil;
			[this->bridge stopScan];
			this->bridge = nil;
		});
	}

	int start_scan() {
		__block NSInteger result;
		on_main(^{ result = [this->bridge startScan]; });
		return (int)result;
	}

	void stop_scan() {
		on_main(^{ [this->bridge stopScan]; });
	}

	String scan_image(const String &path) {
		__block NSInteger result;
		on_main(^{ result = [this->bridge scanImage:ns_string(path)]; });
		return result == 0 ? String("ok") : String();
	}
};

class MijiaControlBridge : public Object {
	GDCLASS(MijiaControlBridge, Object);
	SHMijiaControlBridge *bridge = nil;

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("show_control"), &MijiaControlBridge::show_control);
		ClassDB::bind_method(D_METHOD("hide_control"), &MijiaControlBridge::hide_control);
		ClassDB::bind_method(D_METHOD("take_capture_request"), &MijiaControlBridge::take_capture_request);
		ClassDB::bind_method(D_METHOD("take_diagnostics_request"), &MijiaControlBridge::take_diagnostics_request);
	}

public:
	~MijiaControlBridge() {
		on_main(^{ [this->bridge shutdown]; this->bridge = nil; });
	}

	bool show_control() {
		__block bool shown = false;
		if (@available(iOS 16.0, *)) {
			on_main(^{
				if (!this->bridge) {
					this->bridge = [SHMijiaControlBridge new];
				}
				shown = [this->bridge showControl];
			});
		}
		return shown;
	}

	void hide_control() {
		on_main(^{ [this->bridge hideControl]; });
	}

	bool take_capture_request() {
		__block bool requested = false;
		on_main(^{ requested = [this->bridge takeCaptureRequest]; });
		return requested;
	}

	bool take_diagnostics_request() {
		__block bool requested = false;
		on_main(^{ requested = [this->bridge takeDiagnosticsRequest]; });
		return requested;
	}
};

static RoomPlanBridge *room_plan;
static KeychainBridge *keychain;
static BonjourBridge *bonjour;
static QRScannerBridge *qr_scanner;
static MijiaControlBridge *mijia;

void init_smart_home_native() {
	ClassDB::register_class<RoomPlanBridge>();
	ClassDB::register_class<KeychainBridge>();
	ClassDB::register_class<BonjourBridge>();
	ClassDB::register_class<QRScannerBridge>();
	ClassDB::register_class<MijiaControlBridge>();
	room_plan = memnew(RoomPlanBridge);
	keychain = memnew(KeychainBridge);
	bonjour = memnew(BonjourBridge);
	qr_scanner = memnew(QRScannerBridge);
	mijia = memnew(MijiaControlBridge);
	Engine::get_singleton()->add_singleton(Engine::Singleton("RoomPlanBridge", room_plan));
	Engine::get_singleton()->add_singleton(Engine::Singleton("KeychainBridge", keychain));
	Engine::get_singleton()->add_singleton(Engine::Singleton("BonjourBridge", bonjour));
	Engine::get_singleton()->add_singleton(Engine::Singleton("QRScannerBridge", qr_scanner));
	Engine::get_singleton()->add_singleton(Engine::Singleton("MijiaControlBridge", mijia));
}

void deinit_smart_home_native() {
	Engine::get_singleton()->remove_singleton("MijiaControlBridge");
	Engine::get_singleton()->remove_singleton("QRScannerBridge");
	Engine::get_singleton()->remove_singleton("BonjourBridge");
	Engine::get_singleton()->remove_singleton("KeychainBridge");
	Engine::get_singleton()->remove_singleton("RoomPlanBridge");
	memdelete(qr_scanner);
	memdelete(mijia);
	memdelete(bonjour);
	memdelete(keychain);
	memdelete(room_plan);
}
