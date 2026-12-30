class_name NetConfig
extends RefCounted

## 未來連動設定（原型尚未連線，不要假裝已連動）。
## 網頁版與 Godot 版將共用同一台 Go + WebSocket 伺服器：
## 帳號、鑰匙、解鎖、排行榜走 HTTPS API；房間與對戰同步走 WebSocket。
## 伺服器上線後只要改這裡（或 user://net_config.cfg），不用改玩法程式。

const DEFAULT_API_BASE_URL := "https://api.example.invalid"
const DEFAULT_WEBSOCKET_URL := "wss://api.example.invalid/ws"
const PROTOCOL_VERSION := 1

static func load_config() -> Dictionary:
	var result := {
		"api_base_url": DEFAULT_API_BASE_URL,
		"websocket_url": DEFAULT_WEBSOCKET_URL,
		"protocol_version": PROTOCOL_VERSION,
		"connected": false,
	}
	var cfg := ConfigFile.new()
	if cfg.load("user://net_config.cfg") == OK:
		result["api_base_url"] = str(cfg.get_value("server", "api_base_url", DEFAULT_API_BASE_URL))
		result["websocket_url"] = str(cfg.get_value("server", "websocket_url", DEFAULT_WEBSOCKET_URL))
	return result
