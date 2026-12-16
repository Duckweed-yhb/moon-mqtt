/// MQTT 5.0 reason code 增量映射（M5.3 第三段）。
///
/// **本表是按实际链路增长的白名单，不是 5.0 全量表**；未映射的码保留原始数值并
/// 分类为 Unknown（`known = None`，`name() = None`），不猜名字，也不把未知码塞进
/// 已知枚举。5.0 全量 reason code 的一次性铺开仍是永久不做项。
///
/// 本轮白名单（14 条）：
/// - SUBACK：0x00 / 0x01 / 0x02；
/// - PUBACK / PUBREC：0x10 / 0x80 / 0x83 / 0x87 / 0x97；
/// - DISCONNECT：0x00 / 0x8B / 0x8D / 0x93 / 0x9C / 0x9D。

///|
/// reason code 所属报文语境（同一字节在不同报文里含义不同，例如 0x00）。
#derive(Eq, Debug)
pub enum ReasonCodeContext {
  Suback
  PubackPubrec
  Disconnect
}

///|
pub extend ReasonCodeContext with Eq::{not_equal, equal}

///|
pub extend ReasonCodeContext with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 白名单里已映射的原因码名字（不含 Unknown）。
#derive(Eq, Debug)
pub enum KnownReasonCode {
  SubackSuccess0
  SubackSuccess1
  SubackSuccess2
  NoMatchingSubscribers
  UnspecifiedError
  ImplementationSpecificError
  NotAuthorized
  QuotaExceeded
  NormalDisconnection
  ServerShuttingDown
  KeepAliveTimeout
  ReceiveMaximumExceeded
  UseAnotherServer
  ServerMoved
}

///|
pub extend KnownReasonCode with Eq::{not_equal, equal}

///|
pub extend KnownReasonCode with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 一次分类结果：原始数值始终保留；白名单命中时 `known = Some(...)`，否则 Unknown。
pub struct ReasonCode {
  raw : Int32
  known : KnownReasonCode?
  context : ReasonCodeContext
}

///|
/// 按报文语境与原始字节分类 reason code。
pub fn classify_reason_code(
  context : ReasonCodeContext,
  raw : Int32,
) -> ReasonCode {
  let known : KnownReasonCode? = match context {
    ReasonCodeContext::Suback =>
      match raw {
        0x00 => Some(KnownReasonCode::SubackSuccess0)
        0x01 => Some(KnownReasonCode::SubackSuccess1)
        0x02 => Some(KnownReasonCode::SubackSuccess2)
        _ => None
      }
    ReasonCodeContext::PubackPubrec =>
      match raw {
        0x10 => Some(KnownReasonCode::NoMatchingSubscribers)
        0x80 => Some(KnownReasonCode::UnspecifiedError)
        0x83 => Some(KnownReasonCode::ImplementationSpecificError)
        0x87 => Some(KnownReasonCode::NotAuthorized)
        0x97 => Some(KnownReasonCode::QuotaExceeded)
        _ => None
      }
    ReasonCodeContext::Disconnect =>
      match raw {
        0x00 => Some(KnownReasonCode::NormalDisconnection)
        0x8B => Some(KnownReasonCode::ServerShuttingDown)
        0x8D => Some(KnownReasonCode::KeepAliveTimeout)
        0x93 => Some(KnownReasonCode::ReceiveMaximumExceeded)
        0x9C => Some(KnownReasonCode::UseAnotherServer)
        0x9D => Some(KnownReasonCode::ServerMoved)
        _ => None
      }
  }
  { raw, known, context, }
}

///|
/// SUBACK 语境分类（0x00/0x01/0x02 为白名单）。
pub fn classify_suback_reason(raw : Int32) -> ReasonCode {
  classify_reason_code(ReasonCodeContext::Suback, raw)
}

///|
/// PUBACK / PUBREC 语境分类（0x10/0x80/0x83/0x87/0x97 为白名单）。
pub fn classify_puback_pubrec_reason(raw : Int32) -> ReasonCode {
  classify_reason_code(ReasonCodeContext::PubackPubrec, raw)
}

///|
/// DISCONNECT 语境分类（0x00/0x8B/0x8D/0x93/0x9C/0x9D 为白名单）。
pub fn classify_disconnect_reason(raw : Int32) -> ReasonCode {
  classify_reason_code(ReasonCodeContext::Disconnect, raw)
}

///|
/// 原始数值（未知码也原样保留）。
pub fn ReasonCode::raw(self : ReasonCode) -> Int32 {
  self.raw
}

///|
/// 白名单命中的枚举；未命中返回 None（Unknown），不猜名字。
pub fn ReasonCode::known(self : ReasonCode) -> KnownReasonCode? {
  self.known
}

///|
/// 是否未映射（Unknown）。
pub fn ReasonCode::is_unknown(self : ReasonCode) -> Bool {
  match self.known {
    None => true
    Some(_) => false
  }
}

///|
/// 白名单名字；未知码返回 None。
pub fn ReasonCode::name(self : ReasonCode) -> String? {
  match self.known {
    None => None
    Some(k) =>
      Some(
        match k {
          KnownReasonCode::SubackSuccess0 => "Granted QoS 0"
          KnownReasonCode::SubackSuccess1 => "Granted QoS 1"
          KnownReasonCode::SubackSuccess2 => "Granted QoS 2"
          KnownReasonCode::NoMatchingSubscribers => "No matching subscribers"
          KnownReasonCode::UnspecifiedError => "Unspecified error"
          KnownReasonCode::ImplementationSpecificError =>
            "Implementation specific error"
          KnownReasonCode::NotAuthorized => "Not authorized"
          KnownReasonCode::QuotaExceeded => "Quota exceeded"
          KnownReasonCode::NormalDisconnection => "Normal disconnection"
          KnownReasonCode::ServerShuttingDown => "Server shutting down"
          KnownReasonCode::KeepAliveTimeout => "Keep Alive timeout"
          KnownReasonCode::ReceiveMaximumExceeded => "Receive Maximum exceeded"
          KnownReasonCode::UseAnotherServer => "Use another server"
          KnownReasonCode::ServerMoved => "Server moved"
        },
      )
  }
}

///|
/// 便利函数：直接取白名单名字，未映射返回 None。
pub fn reason_code_name(context : ReasonCodeContext, raw : Int32) -> String? {
  classify_reason_code(context, raw).name()
}
