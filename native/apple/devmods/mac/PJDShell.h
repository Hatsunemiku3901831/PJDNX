#pragma once
#import <Cocoa/Cocoa.h>

#define PJD_SHOT_FAILED @"截图未保存"
#define PJD_SHOT_SAVED @"截图已保存"
#define PJD_SHOT_SAVING @"正在保存截图…"
#define PJD_USER_CHOOSE @"选择用户"
#define PJD_USER_ADD @"添加用户"
#define PJD_USER_HELP @"请选择游玩用户。每位用户的进度独立保存。"
#define PJD_USER_SELECT @"选择"
#define PJD_USER_SKIP @"跳过"
#define PJD_USER_SLOT @"%s（用户 %d）%s"
#define PJD_USER_BUSY " - 使用中"
#define PJD_PREPARING @"正在准备着色器…"
#define PJD_INPUT @"输入"
#define PJD_MIN_LENGTH @"\n至少要输入 %d 个字符。"
#define PJD_ERROR @"错误"
#define PJD_ERROR_CODE @"错误码 "
#define PJD_GAME_ERROR @"游戏报错了。"
#define PJD_DLC_ERROR @"这个版本的游戏用不了这份 DLC。"
#define PJD_VERSION_ERROR @"这个版本的游戏用不了。"
#define PJD_QUIT @"退出"
#define PJD_OK @"确定"
#define PJD_CANCEL @"取消"

NSMenu *pjd_menu(id view, id shots, BOOL top, BOOL fixedTop, BOOL pause, BOOL fixedFocus, BOOL muted);
NSAlert *pjd_save_alert(int err);
NSAlert *pjd_gpu_alert(void);
