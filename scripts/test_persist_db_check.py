"""fail-fast 第二分支的纯函数单测。

覆盖三种库文件状态：存在但不可读、存在但内容损坏（由 broker 日志标记判定）、
正常可读。不启动 broker、不连 MQTT，只校验 inspect / 日志扫描 / 异常文本三条
纯函数路径。
"""

import os
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import check_mosquitto_interop as harness


class InspectPersistDbTest(unittest.TestCase):
    def test_missing_db(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            result = harness.inspect_persist_db(db)
            self.assertFalse(result["exists"])
            self.assertFalse(result["readable"])

    @unittest.skipUnless(os.name == "posix", "chmod 000 不可读只在 POSIX 可复现")
    def test_unreadable_db_carries_eaccess(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            db.write_bytes(b"not-a-real-db")
            os.chmod(db, 0o000)
            try:
                result = harness.inspect_persist_db(db)
                self.assertTrue(result["exists"])
                self.assertFalse(result["readable"])
                self.assertIn("EACCES", result["detail"])
                self.assertIn(str(db), result["detail"])
            finally:
                os.chmod(db, 0o600)

    def test_corrupt_marker_detected_from_broker_log(self) -> None:
        failure = harness.db_load_failure(
            [
                "1700000000: New connection from 127.0.0.1 on port 1883",
                "Error: Unable to open database file /tmp/x/mosquitto.db: corrupt",
            ]
        )
        self.assertIsNotNone(failure)
        self.assertIn("corrupt", failure)
        self.assertIsNone(
            harness.db_load_failure(
                [
                    "1700000000: New connection",
                    "1700000000: mosquitto version 2.0.22 running",
                ]
            )
        )

    def test_normal_db_readable(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            db.write_bytes(b"schema-flag")
            result = harness.inspect_persist_db(db)
            self.assertTrue(result["exists"])
            self.assertTrue(result["readable"])
            self.assertIsNone(harness.db_load_failure(["broker started"]))

    def test_errno_text_format(self) -> None:
        try:
            open(pathlib.Path("/nonexistent-dir-xyz") / "x", "rb")
        except OSError as error:
            text = harness.errno_text(error)
            self.assertIn("ENOENT", text)
        else:  # pragma: no cover
            self.fail("expected OSError")


class AssertRecoverableTest(unittest.TestCase):
    @unittest.skipUnless(os.name == "posix", "chmod 000 不可读只在 POSIX 可复现")
    def test_unreadable_db_raises_with_path_and_errno(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            db.write_bytes(b"not-a-real-db")
            os.chmod(db, 0o000)
            try:
                with self.assertRaises(RuntimeError) as ctx:
                    harness.assert_persist_db_recoverable(db, [])
                message = str(ctx.exception)
                self.assertIn("unreadable after restart", message)
                self.assertIn("EACCES", message)
                self.assertIn(str(db), message)
            finally:
                os.chmod(db, 0o600)

    def test_corrupt_log_raises(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            db.write_bytes(b"garbage")
            log = [
                "Error saving in-memory database, unable to open "
                "/var/lib/mosquitto/x/mosquitto.db.new for writing.",
                "Error: Permission denied.",
            ]
            with self.assertRaises(RuntimeError) as ctx:
                harness.assert_persist_db_recoverable(db, log)
            message = str(ctx.exception)
            self.assertIn("failed to load after restart", message)
            self.assertIn(str(db), message)

    def test_recoverable_returns_inspection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db = pathlib.Path(tmp) / "mosquitto.db"
            db.write_bytes(b"schema-flag")
            inspection = harness.assert_persist_db_recoverable(db, ["broker started"])
            self.assertTrue(inspection["readable"])


if __name__ == "__main__":
    unittest.main()
