"""用合成数据预览三分组、长列表、空看板及同步异常。"""
import json
import subprocess
import sys
import time
from pathlib import Path
from uuid import UUID


def sample(folder, binary):
    now = time.time()
    tasks = {}
    def add(tool,status,title,summary="",decision="",next_step="",level="L1",read=False):
        cid = str(UUID(int=len(tasks)+1))
        tid = tool+":"+cid
        tasks[tid] = dict(
            id=tid, tool=tool, conversationId=cid, title=title, status=status,
            workspace="", workspaceLabel="独立对话", branch="", riskLevel=level, summary=summary,
            completed="",verification="", decision=decision, nextStep=next_step, pinNote="",
            unread=not read and status!="running", archived=False, startedAt=now-700,
            updatedAt=now-90*(1+len(tasks)), turnKey="preview",revision="sample"
        )
    def shoot(name, items, error=None):
        path = folder/name
        path.mkdir(exist_ok=True,parents=True)
        state = path/"state.json"
        data = json.dumps(dict(version=2,updatedAt=now,tasks=items,syncErrors=error or {}),ensure_ascii=False)
        state.write_text(data)
        args = [str(binary), "--snapshot", str(path)]
        if name in ("preview", "review", "long", "memo", "memo-wrap"):
            for old in path.glob("move-*.png"):
                old.unlink()
            args.append("--cycle-displays")
        subprocess.run(args, check=True)
        assert state.read_text()==data
        for view in ("expanded","collapsed","expanded-light","collapsed-light"):
            assert (path/(view+".png")).read_bytes().startswith(b"\x89PNG")

    add("codex","waiting_decision","纸月星球｜挑选云朵颜色",
        decision="给小鲸鱼画蓝色还是紫色的云？",level="L2",read=True)
    add("agy","reply","星光邮局｜寄出月亮信笺","三封信已交给萤火虫，天黑前就能飞到蘑菇岛。")
    add("codex","running","糖果山谷｜绘制饼干地图")
    add("agy","running","泡泡海湾｜编写海星童谣")
    shoot("preview",tasks)
    first = next(iter(tasks.values()))
    shoot("review", {first["id"]: dict(first, status="ready_review")})
    shoot("empty",{})
    single = {key:dict(task, title="星星牧场｜给月兔织围巾") for key,task in tasks.items()
              if task["status"]=="running" and task["tool"]=="codex"}
    shoot("single",single)
    shoot("memo", {key:dict(task, pinNote="摘星星") for key,task in single.items()})
    shoot("memo-wrap", {key:dict(task, pinNote="摘星星，用三颗星星织一条围巾，给月兔系上蝴蝶结，再请云朵裁缝缝两只装月光的口袋。")
                        for key,task in single.items()})
    add("agy","blocked","胡萝卜城堡｜寻找钥匙","兔子骑士还没找到南瓜门的钥匙。",
        next_step="去问问守桥的猫头鹰。",level="L2")
    for n in range(7):
        add("codex","ready_review",f"第 {n+1} 页｜彩虹图鉴","请数一数小精灵的翅膀。",level="L2")
    shoot("overflow",tasks,{"agy":"暂时无法同步"})
    items = list(tasks.values())
    items[0].update(title="纸月星球｜为飞过泡泡海湾的小鲸鱼挑选云朵颜色和星光披风",
                    decision="给小鲸鱼画蓝色还是紫色的云？如果小鲸鱼想在夜空里开一间糖果铺，要不要再给它画一件缀满星星的披风？",
                    pinNote="给小鲸鱼留一罐彩虹糖，再装两片月光。", workspaceLabel="纸月星球",branch="storybook")
    items[2]["title"] = "糖果山谷｜绘制一张从饼干小屋出发经过棉花糖树林的寻宝地图"
    shoot("long",{t["id"]:t for t in items[:3]})


if __name__ == "__main__":
    sample(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
