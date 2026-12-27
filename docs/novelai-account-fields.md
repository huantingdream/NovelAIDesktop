# NovelAI 账号查询字段对照

本文对照 [NovelAI 图片服务的 OpenAPI 定义](https://image.novelai.net/docs/openapi.json)、[订阅说明](https://docs.novelai.net/en/subscription/) 和 [Opus 额度常见问题](https://docs.novelai.net/en/faq/)，介绍客户端的订阅刷新和账号显示。字段是否实际返回取决于服务端和账号类型。测试使用模拟响应。

## 日常刷新

主请求是 `GET /user/subscription`。应用处理全部 12 个顶层字段。会员、Anlas 与 Opus 额度保留在「用量」页概览，详细信息收在下方的「账号详情」中。缺失的可选项不显示，明确返回的 0 和否会保留。

| 字段 | 当前用途 |
| --- | --- |
| `tier` | 会员级别、模型权益、生成费用预估 |
| `active` | 订阅是否有效、是否启用 Opus 自动刷新 |
| `expiresAt` | 到期日期，兼容秒和毫秒时间戳 |
| `trainingStepsLeft` | `fixedTrainingStepsLeft` 是订阅 Anlas，`purchasedTrainingSteps` 是购买的 Anlas；应用分别显示并计算总额 |
| `usage` | 下表列出的 V5 额度数据 |
| `isGracePeriod` | 会员卡提示是否处于宽限期。订阅是否生效仍以 `active` 为准，不单凭到期时间推断 |
| `perks` | 会员卡显示服务端给出的上下文上限 `contextTokens`。详情还显示模型训练步数 `moduleTrainingSteps`、初始优先级 `startPriority`、最高优先级次数上限 `maxPriorityActions` 和不限次数标记 `unlimitedMaxPriority` |
| `paymentProcessor`、`isPaypal` | 已识别的支付渠道和是否使用 PayPal |
| `paymentProcessorData` | 接口未规定内部结构。仅在明确返回且格式可识别时显示订阅状态 `status`、下次付款时间 `nextPaymentAt` 和到期后取消标记 `cancelAtPeriodEnd`。不根据订阅到期日推算扣款日 |
| `accountType`、`isNewCustomer` | 账号类型编号和新客户标记。接口未给出编号含义，不据此调整权益或计费 |

## 图表读法

- Anlas 环形图以当前总余额为分母，分开显示订阅和另购两部分。余额为零时显示空环。
- 任务优先级环形图使用 `priority.maxPriorityActions` 作为剩余次数，使用 `perks.maxPriorityActions` 作为上限。只有次数有限、上限有效且两个数值相符时才绘制比例。不限次数的有效订阅显示 ∞。
- 试用条形图使用相同的次数刻度比较写文和生图。接口没有提供试用总量，因此不计算试用剩余百分比。只返回其中一项时直接显示该项次数。

## Opus V5 生图额度

| `usage` 子字段 | 含义与处理 |
| --- | --- |
| `percent` | 常规剩余百分比。保留超过 100% 的数值 |
| `purchasedPercent` | 额外额度，最高 400%，单独显示 |
| `isNegative` | 服务端标记额度不可用时，符合 Opus 额度条件的 V5 单图改为提示预计 Anlas 消耗。只显示 0% 不代表服务端已判定不可用 |
| `timeUntilNextPercent` | 从当前水平增加 1 个百分点的预计秒数。0 可表示达到上限后暂停恢复。不能据此推算下一整数刻度的精确时间 |

常规额度先消耗，随后使用额外额度。接口没有给出剩余免费张数，也没有给出每张图的精确额度扣减值。生成按钮旁的 Anlas 是本地估计，实际以服务端结算为准。符合 Opus 额度条件的 V5 单图在生成前缺少有效读数时，历史记录和计费构成会单列「费用未知」。

有效 Opus 订阅在应用可见时每 5 分钟检查一次，失败时保留上次读数并间隔 10 分钟再试。隐藏时暂停周期查询，回来时若已到期则补查。用量页可以手动刷新。`checkedAt` 是本机记录的检查时间。没有 `usage` 或数据不完整时按未知处理。

## 其他账号数据

生图和图片处理结束后，客户端会向服务端补查余额与额度，批量任务部分成功也会补查。使用 NovelAI 原生模型续写后，即使服务端停止且没有返回正文，也会重新读取账户信息。第三方写作接口不触发这项查询。从客户端的「管理订阅」或「购买 Anlas」切回应用时会补查一次。已有查询未结束时，期间发生的多次操作合并到下一次补查。

进入「用量」页时，应用按需并行查询 `GET /user/priority` 和 `GET /user/information`。在该页登录、手动刷新余额或完成 Opus 周期刷新后也会更新详情。短时间切换页面可复用 5 分钟内的结果。其他页面的 V5 检查不会单独请求这两项。若订阅端点返回 404，应用会回退到 `GET /user/data` 并复用其中的订阅、优先级和账号信息。

两项详情独立更新，某项请求失败时保留同一账号上次读数并提示，不影响 Anlas 或 V5 额度。退出或更换账号时清空详情并忽略旧请求的返回值。日期和时间按本机时区显示。

| 数据 | 使用情况 |
| --- | --- |
| `priority` | 当前任务优先级 `taskPriority`、优先次数 `maxPriorityActions` 和下次补充时间 `nextRefillAt`。优先次数与 V5 生图额度分别恢复 |
| `information.plainTextEmail`、`accountCreatedAt`、`loginMethod` | 账号概览显示脱敏邮箱，详情显示创建时间和已识别的登录方式。Drive 归属识别保持原有逻辑 |
| `information.trialActivated`、`trialActionsLeft`、`trialImagesLeft` | 试用状态、剩余写文次数与剩余试用图片数。试用图片数不计入 Opus V5 额度 |
| `information.emailVerified`、`emailVerificationLetterSent`、`hasPlaintextEmail`、`allowMarketingEmails`、`needsAddressChange` | 邮箱验证、验证邮件发送、服务端明文邮箱存储、营销邮件许可及更新地址提示 |
| `information.banStatus`、`banMessage` | 已识别的账号限制状态和是否有限制通知。不会显示或保存通知原文 |
| `keystore`、`settings` | 不用于用量展示，不将原始内容写入备份或日志 |

新增订阅字段中，仅宽限期和会员权益随原有订阅缓存保存。账号提示中的邮箱会脱敏。优先级、试用、账号状态和支付摘要仅在内存中使用。支付原始响应、客户标识等不会进入界面或缓存。

代码入口见 [订阅解析](../lib/core/services/novelai_auth.dart)、[额度模型](../lib/core/models/account_models.dart)、[刷新调度](../lib/app/app_controller.dart)、[用量页](../lib/features/account/account_usage_page.dart)、[余额环形图](../lib/features/account/anlas_balance_tile.dart)、[账号详情与图表](../lib/features/account/account_details.dart) 与 [费用预估](../lib/core/services/novelai_api.dart)。
