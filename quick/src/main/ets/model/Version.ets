/**
 * 应用版本号（界面显示与配置包元数据的唯一来源）。
 *
 * ⚠️ 发版时必须与 `AppScope/app.json5` 的 `versionName` **一起**改，且 `versionCode`
 *    要递增（应用市场靠它判定是不是新版本）。那份是系统与安装器读的，这份供界面
 *    与配置包使用 —— 两边对不上，就会出现「设置里写着 A、安装信息里写着 B」。
 *
 * 以前版本号散在三处硬编码（AboutDialog / MonitorPanel / Index 的配置包元数据），
 * 而 README 的发版清单里只列了前两处，第三处每回发版都得靠肉眼想起来。收敛到
 * 这里之后，清单只需盯「本文件 + app.json5」两处即可。
 */
export const APP_VERSION: string = '2.6.4';
