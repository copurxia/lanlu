package lanlu.contexts.ai.domain

import std.collection.*
import std.io.ByteBuffer
import stdx.encoding.json.stream.*
import lanlu.shared.utils.*

/**
 * 选择卡片中的一个选项：label 为展示文本，description 为可选说明。
 */
public class AiChoiceOption {
    public let label: String
    public let description: String

    public init(label: String, description: String) {
        this.label = label
        this.description = description
    }
}

/**
 * 助手向用户展示的选择卡片（lanlu_ask_user 工具产出）。
 *
 * 模型给出 question 与 2-6 个选项，服务端在本轮结束后把卡片随 SSE 发给前端；
 * 用户点击某个选项后，前端把选项文本作为下一条用户消息继续对话。
 */
public class AiChoice {
    public let id: String
    public let title: String
    public let options: ArrayList<AiChoiceOption>

    public init(id: String, title: String, options: ArrayList<AiChoiceOption>) {
        this.id = id
        this.title = title
        this.options = options
    }

    /**
     * 从 lanlu_ask_user 工具参数解析选择卡片。
     * 成功返回 (Some(choice), "")；参数不合法返回 (None, 可回显给模型的错误信息)。
     */
    public static func parse(argumentsJson: String): (Option<AiChoice>, String) {
        let trimmed = argumentsJson.trimAscii()
        if (trimmed.size == 0) {
            return (None, "Missing required parameter: question")
        }
        var question = ""
        let rawOptions = ArrayList<AiChoiceOption>()
        try {
            let buf = ByteBuffer()
            unsafe { buf.write(trimmed.rawData()) }
            let r = JsonReader(buf)
            if (r.peek() != Some(BeginObject)) {
                return (None, "Invalid arguments: expected a JSON object")
            }
            r.startObject()
            while (r.peek() != EndObject) {
                match (r.readName()) {
                    case "question" => question = readStringValue(r)
                    case "title" =>
                        let value = readStringValue(r)
                        if (question.size == 0) {
                            question = value
                        }
                    case "options" =>
                        if (r.peek() == Some(BeginArray)) {
                            r.startArray()
                            while (r.peek() != EndArray) {
                                if (r.peek() == Some(BeginObject)) {
                                    var label = ""
                                    var description = ""
                                    r.startObject()
                                    while (r.peek() != EndObject) {
                                        match (r.readName()) {
                                            case "label" => label = readStringValue(r)
                                            case "value" =>
                                                let value = readStringValue(r)
                                                if (label.size == 0) {
                                                    label = value
                                                }
                                            case "description" => description = readStringValue(r)
                                            case _ => r.skip()
                                        }
                                    }
                                    r.endObject()
                                    let trimmedLabel = label.trimAscii()
                                    if (trimmedLabel.size > 0) {
                                        rawOptions.add(AiChoiceOption(trimmedLabel, description.trimAscii()))
                                    }
                                } else {
                                    let trimmedLabel = readStringValue(r).trimAscii()
                                    if (trimmedLabel.size > 0) {
                                        rawOptions.add(AiChoiceOption(trimmedLabel, ""))
                                    }
                                }
                            }
                            r.endArray()
                        } else {
                            r.skip()
                        }
                    case _ => r.skip()
                }
            }
            r.endObject()
        } catch (e: Exception) {
            return (None, "Invalid arguments: ${e.message}")
        }
        let title = question.trimAscii()
        if (title.size == 0) {
            return (None, "Missing required parameter: question")
        }
        let options = ArrayList<AiChoiceOption>()
        let seen = HashMap<String, Bool>()
        for (opt in rawOptions) {
            if (seen.contains(opt.label) || options.size >= 6) {
                continue
            }
            seen[opt.label] = true
            options.add(opt)
        }
        if (options.size < 2) {
            return (None, "options must contain at least 2 distinct non-empty items")
        }
        let id = "choice-" + AuthUtils.generateTokenHex(bytesLen: 8)
        (Some(AiChoice(id, title, options)), "")
    }

    private static func readStringValue(r: JsonReader): String {
        let bytes = r.readValueBytes()
        let raw = String.fromUtf8(bytes).trimAscii()
        if (raw.size == 0 || raw == "null") {
            return ""
        }
        try {
            JsonCodec.decode<String>(raw)
        } catch (_: Exception) {
            raw
        }
    }
}
