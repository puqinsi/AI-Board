"""在临时目录验证 WAL 文件回收前后的只读查询。"""
import sqlite3
import sys
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"src"))
import sources


class ReadOnlyTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.path = self.home/".gemini/antigravity/conversation_summaries.db"
        self.path.parent.mkdir(parents=True)
        with closing(sqlite3.connect(self.path)) as db:
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("""CREATE TABLE conversation_summaries(conversation_id PRIMARY KEY,title,status,
                last_modified_time,workspace_uris,last_user_input_time,last_user_input_step_index,step_count,
                killed,source,nesting_depth,parent_conversation_id)""")
            db.execute("INSERT INTO conversation_summaries VALUES ('a','卡片','IDLE',1,'[]',1,0,2,0,'',0,NULL)")
            db.commit()
            db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
        for f in self.path.parent.glob("*.db-*"):
            f.unlink()

    def codex_db(self):
        path = self.home/".codex/state_5.sqlite"
        path.parent.mkdir()
        with closing(sqlite3.connect(path)) as db:
            db.execute("PRAGMA journal_mode=WAL")
            db.executescript("""CREATE TABLE threads(id PRIMARY KEY,name,title,cwd,git_branch,rollout_path,
                  updated_at,archived,attached_thread_parent_id,source);
                CREATE TABLE thread_read_receipts(thread_id PRIMARY KEY,first_unread_turn,last_published_turn);
                INSERT INTO threads VALUES('t','','标题','','','',1,0,NULL,'vscode');
                INSERT INTO thread_read_receipts VALUES('t','turn','turn');""")
            db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
        self.retire_sidecars(path)
        return path

    def retire_sidecars(self, path):
        # macOS 的 SQLite 可能保留空 WAL。仅处理测试目录内已经写回主库的合成样本。
        self.assertEqual(path.parent, self.home/".codex")
        wal = Path(str(path)+"-wal")
        if wal.exists():
            self.assertEqual(wal.stat().st_size, 0)
            wal.unlink()
        Path(str(path)+"-shm").unlink(missing_ok=True)

    def test_codex_idle_active_idle(self):
        path = self.codex_db()
        first = path.read_bytes()
        self.assertIsNotNone(sources._checkpoint(path))
        self.assertEqual(sources.rows(self.home, 'codex')[0]['first_unread_turn'], 'turn')
        self.assertEqual(sources.rows(self.home, 'codex', 'other'), [])
        self.assertEqual(path.read_bytes(), first)
        self.assertEqual(list(path.parent.iterdir()), [path])
        with closing(sqlite3.connect(path)) as db:
            db.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
            db.commit()
            self.assertGreater(Path(str(path)+'-wal').stat().st_size, 0)
            for target in (None, 't'):
                self.assertIsNone(sources.rows(self.home, 'codex', target)[0]['first_unread_turn'])
            db.execute('PRAGMA wal_checkpoint(TRUNCATE)').fetchall()
        self.retire_sidecars(path)
        self.assertIsNotNone(sources._checkpoint(path))
        self.assertIsNone(sources.rows(self.home, 'codex')[0]['first_unread_turn'])

    def test_sidecar_blocks_immutable(self):
        path = self.codex_db()
        for ext in ('-wal', '-shm', '-journal'):
            sidecar = Path(str(path)+ext)
            sidecar.touch()
            with patch.object(sources, '_query', side_effect=sqlite3.OperationalError("unable to open database file")) as q:
                with self.assertRaises(sqlite3.OperationalError):
                    sources.rows(self.home, 'codex')
                self.assertEqual(q.call_count, 2)
                self.assertTrue(all("immutable" not in call.args[0] for call in q.call_args_list))
            sidecar.unlink()

    def test_codex_writer_returns_mid_query(self):
        path = self.codex_db()
        query = sources._query
        calls = []
        writers = []
        def wake(uri, sql, args):
            calls.append("immutable" in uri)
            if len(calls) == 1:
                raise sqlite3.OperationalError("unable to open database file")
            result = query(uri, sql, args)
            if calls[-1]:
                db = sqlite3.connect(path)
                writers.append(db)
                db.execute("UPDATE thread_read_receipts SET first_unread_turn=NULL")
                db.commit()
            return result
        try:
            with patch.object(sources, "_query", side_effect=wake):
                self.assertIsNone(sources.rows(self.home, "codex", "t")[0]["first_unread_turn"])
            self.assertEqual(calls, [False, True, False])
        finally:
            for db in writers:
                db.close()

    def test_locked_then_recovers(self):
        path = self.codex_db()
        with patch.object(sources, "_query", side_effect=[sqlite3.OperationalError("database is locked"),
                                                           [{"id":"t"}]]) as q:
            self.assertEqual(sources.rows(self.home, "codex"), [{"id":"t"}])
            self.assertEqual(q.call_count, 2)
            self.assertTrue(all("immutable" not in call.args[0] for call in q.call_args_list))

    def test_checkpointed(self):
        original = self.path.read_bytes()
        self.assertEqual([r['id'] for r in sources.rows(self.home,'agy')], ['a'])
        self.assertEqual(sources.rows(self.home,'agy','b'), [])
        self.assertEqual(self.path.read_bytes(), original)
        self.assertEqual(list(self.path.parent.iterdir()),[self.path])

    def test_newer_wal(self):
        with closing(sqlite3.connect(self.path)) as writer:
            writer.execute("UPDATE conversation_summaries SET title='新结果'")
            writer.commit()
            self.assertGreater(Path(str(self.path)+'-wal').stat().st_size, 0)
            self.assertEqual(sources.rows(self.home,'agy','a')[0]['title'],'新结果')

    def test_unavailable_with_wal(self):
        Path(str(self.path)+"-wal").write_bytes(b"unavailable")
        with patch.object(sources,"_query",side_effect=sqlite3.OperationalError("unable to open database file")) as call:
            with self.assertRaises(sqlite3.OperationalError):
                sources.rows(self.home, "agy")
            self.assertEqual(call.call_count,2)
            self.assertTrue(all("immutable" not in call.args[0] for call in call.call_args_list))

    def test_change_during_read(self):
        original = sources._query
        def changed(uri, sql, args):
            if "immutable" not in uri:
                raise sqlite3.OperationalError("unable to open database file")
            result = original(uri,sql,args)
            Path(str(self.path)+"-wal").touch()
            return result
        with patch.object(sources,"_query",side_effect=changed):
            with self.assertRaises(sqlite3.OperationalError):
                sources.rows(self.home, "agy")

    def test_new_checkpoint_during_read(self):
        original = sources._query
        def changed(uri, sql, args):
            if "immutable" not in uri:
                raise sqlite3.OperationalError("unable to open database file")
            result = original(uri,sql,args)
            with closing(sqlite3.connect(self.path)) as db:
                db.execute("UPDATE conversation_summaries SET title=title||'新'")
                db.commit()
                db.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
            for f in self.path.parent.glob("*.db-*"):
                f.unlink()
            return result
        with patch.object(sources,"_query",side_effect=changed):
            with self.assertRaises(sqlite3.OperationalError):
                sources.rows(self.home, "agy")
        self.assertEqual(sources.rows(self.home,'agy')[0]['title'],'卡片新新')
