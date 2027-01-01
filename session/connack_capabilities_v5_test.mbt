///|
/// MQTT 5.0 M5.3 第十五段：CONNACK 服务器能力策略白盒。
///
/// 覆盖五项能力属性缺省允许语义、Maximum QoS 限制 PUBLISH QoS、Retain
/// Available=0 禁止 retained PUBLISH、Wildcard/Subscription Identifier/Shared
/// Subscription Available=0 禁止对应订阅行为，以及非法属性值折算错误。

///|
test "connack capabilities defaults allow all outbound behavior" {
  let caps = @session.ConnackCapabilitiesV5::new()
  assert_eq(caps.maximum_qos(), 2)
  assert_true(caps.retain_available())
  assert_true(caps.wildcard_subscription_available())
  assert_true(caps.subscription_identifier_available())
  assert_true(caps.shared_subscription_available())
  let defaults = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new(),
    ) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_eq(defaults.maximum_qos(), 2)
  assert_true(defaults.retain_available())
  assert_true(defaults.wildcard_subscription_available())
  assert_true(defaults.subscription_identifier_available())
  assert_true(defaults.shared_subscription_available())
  match defaults.check_publish(0, true) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match defaults.check_publish(1, true) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match defaults.check_publish(2, true) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match defaults.check_publish(-1, false) {
    Err(e) => assert_eq(e, "publish qos out of range: -1 (expected 0..2)")
    Ok(_) => abort("expected negative qos rejected")
  }
  match defaults.check_publish(3, false) {
    Err(e) => assert_eq(e, "publish qos out of range: 3 (expected 0..2)")
    Ok(_) => abort("expected qos 3 rejected")
  }
  match defaults.check_subscribe("a/+/b/#", Some(7)) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match defaults.check_subscribe("$share/group/topic", Some(7)) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match defaults.check_subscribe("plain/topic", None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
}

///|
test "connack capabilities maximum qos and retain reject" {
  let limits = @protocol.ConnackCapabilitiesV5Properties::new()
    .with_maximum_qos(1)
    .with_retain_available(0)
  let caps = match @session.ConnackCapabilitiesV5::from_properties(limits) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_eq(caps.maximum_qos(), 1)
  assert_true(!caps.retain_available())
  assert_true(caps.wildcard_subscription_available())
  assert_true(caps.subscription_identifier_available())
  assert_true(caps.shared_subscription_available())
  match caps.check_publish_qos(0) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_publish_qos(1) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_publish_qos(2) {
    Err(e) => assert_eq(e, "publish qos 2 exceeds server maximum qos 1")
    Ok(_) => abort("expected qos 2 over maximum rejected")
  }
  match caps.check_publish_qos(3) {
    Err(e) => assert_eq(e, "publish qos out of range: 3 (expected 0..2)")
    Ok(_) => abort("expected qos 3 out of range")
  }
  match caps.check_publish_retain(false) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_publish_retain(true) {
    Err(e) => assert_eq(e, "retain not supported: server retain available=0")
    Ok(_) => abort("expected retained publish rejected")
  }
  match caps.check_publish(2, false) {
    Err(e) => assert_eq(e, "publish qos 2 exceeds server maximum qos 1")
    Ok(_) => abort("expected publish qos 2 rejected")
  }
  match caps.check_publish(1, true) {
    Err(e) => assert_eq(e, "retain not supported: server retain available=0")
    Ok(_) => abort("expected retained publish rejected")
  }
  match caps.check_publish(1, false) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let qos0 = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_maximum_qos(0),
    ) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_eq(qos0.maximum_qos(), 0)
  match qos0.check_publish_qos(0) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match qos0.check_publish_qos(1) {
    Err(e) => assert_eq(e, "publish qos 1 exceeds server maximum qos 0")
    Ok(_) => abort("expected qos 1 rejected when maximum qos=0")
  }
  match qos0.check_publish(0, true) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
}

///|
test "connack capabilities wildcard and subscription identifier reject" {
  let limited = @protocol.ConnackCapabilitiesV5Properties::new()
    .with_wildcard_subscription_available(0)
    .with_subscription_identifier_available(0)
  let caps = match @session.ConnackCapabilitiesV5::from_properties(limited) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_true(!caps.wildcard_subscription_available())
  assert_true(!caps.subscription_identifier_available())
  assert_eq(caps.maximum_qos(), 2)
  assert_true(caps.retain_available())
  assert_true(caps.shared_subscription_available())
  match caps.check_wildcard_subscription("a/+/b") {
    Err(e) =>
      assert_eq(
        e, "wildcard subscription not supported: server wildcard subscription available=0",
      )
    Ok(_) => abort("expected + wildcard rejected")
  }
  match caps.check_wildcard_subscription("a/#") {
    Err(e) =>
      assert_eq(
        e, "wildcard subscription not supported: server wildcard subscription available=0",
      )
    Ok(_) => abort("expected # wildcard rejected")
  }
  match caps.check_wildcard_subscription("a/b") {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_subscription_identifier(Some(5)) {
    Err(e) =>
      assert_eq(
        e, "subscription identifier not supported: server subscription identifier available=0",
      )
    Ok(_) => abort("expected subscription identifier rejected")
  }
  match caps.check_subscription_identifier(None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_subscribe("a/+/b", Some(5)) {
    Err(e) =>
      assert_eq(
        e, "wildcard subscription not supported: server wildcard subscription available=0",
      )
    Ok(_) => abort("expected wildcard error first")
  }
  match caps.check_subscribe("a/b", Some(5)) {
    Err(e) =>
      assert_eq(
        e, "subscription identifier not supported: server subscription identifier available=0",
      )
    Ok(_) => abort("expected subscription identifier rejected")
  }
  match caps.check_subscribe("a/b", None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
}

///|
test "connack capabilities shared subscription and invalid properties" {
  let limited = @protocol.ConnackCapabilitiesV5Properties::new()
    .with_wildcard_subscription_available(0)
    .with_subscription_identifier_available(0)
    .with_shared_subscription_available(0)
  let caps = match @session.ConnackCapabilitiesV5::from_properties(limited) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_true(!caps.shared_subscription_available())
  match caps.check_shared_subscription("$share/group/topic") {
    Err(e) =>
      assert_eq(
        e, "shared subscription not supported: server shared subscription available=0",
      )
    Ok(_) => abort("expected shared subscription rejected")
  }
  match caps.check_shared_subscription("$shareless/topic") {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match caps.check_subscribe("$share/group/a/#", Some(5)) {
    Err(e) =>
      assert_eq(
        e, "shared subscription not supported: server shared subscription available=0",
      )
    Ok(_) => abort("expected shared error first")
  }
  match caps.check_subscribe("a/+/b", None) {
    Err(e) =>
      assert_eq(
        e, "wildcard subscription not supported: server wildcard subscription available=0",
      )
    Ok(_) => abort("expected wildcard error")
  }
  match caps.check_subscribe("a/b", Some(1)) {
    Err(e) =>
      assert_eq(
        e, "subscription identifier not supported: server subscription identifier available=0",
      )
    Ok(_) => abort("expected subscription identifier error")
  }
  let bad_max = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_maximum_qos(2),
    ) {
    Err(e) => e
    Ok(_) => abort("expected invalid maximum qos rejected")
  }
  assert_eq(bad_max, "maximum qos out of range: 2 (expected 0..1)")
  let bad_retain = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_retain_available(2),
    ) {
    Err(e) => e
    Ok(_) => abort("expected invalid retain available rejected")
  }
  assert_eq(bad_retain, "retain available out of range: 2 (expected 0..1)")
  let bad_wildcard = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_wildcard_subscription_available(
        -1,
      ),
    ) {
    Err(e) => e
    Ok(_) => abort("expected invalid wildcard available rejected")
  }
  assert_eq(
    bad_wildcard, "wildcard subscription available out of range: -1 (expected 0..1)",
  )
  let bad_subid = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_subscription_identifier_available(
        2,
      ),
    ) {
    Err(e) => e
    Ok(_) =>
      abort("expected invalid subscription identifier available rejected")
  }
  assert_eq(
    bad_subid, "subscription identifier available out of range: 2 (expected 0..1)",
  )
  let bad_shared = match
    @session.ConnackCapabilitiesV5::from_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_shared_subscription_available(
        2,
      ),
    ) {
    Err(e) => e
    Ok(_) => abort("expected invalid shared available rejected")
  }
  assert_eq(
    bad_shared, "shared subscription available out of range: 2 (expected 0..1)",
  )
}
