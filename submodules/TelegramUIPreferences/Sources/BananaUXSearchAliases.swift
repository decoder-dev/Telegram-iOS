import Foundation

/// A small, static synonym table for Settings search. It extends the existing index
/// without a scan, an AI request, a timer, or touching message content.
public enum BananaUXSearchAliases {
    public static func terms(settingId: Int32) -> [String] {
        switch settingId {
        case 10: return ["read receipts", "blue ticks", "mark as read", "прочитано", "галочки", "отметка прочтения"]
        case 12: return ["online status", "presence", "онлайн", "статус в сети"]
        case 50: return ["more chats on screen", "list density", "больше чатов", "плотность списка"]
        case 51: return ["compact previews", "short preview", "короткие превью", "компактные сообщения"]
        case 59: return ["all chats folder", "hide all chats", "все чаты", "скрыть вкладку"]
        case 61: return ["restore folder", "remember tab", "последняя папка", "запомнить вкладку"]
        case 144: return ["faster downloads", "save data", "скорость скачивания", "трафик"]
        case 146: return ["background connection", "battery", "фоновые процессы", "батарея"]
        case 1515: return ["stop voice autoplay", "audio next", "автопроигрывание голосовых", "следующее голосовое"]
        case 1516: return ["stop round video autoplay", "video next", "автопроигрывание кружков"]
        case 1541: return ["snowflakes", "seasonal effects", "снежинки", "новогодний эффект"]
        case 1549: return ["search button", "search bar", "кнопка поиска", "поле поиска"]
        case 1559: return ["prevent accidental sending", "voice confirmation", "случайная отправка", "подтвердить голосовое"]
        case 1560: return ["typing indicator", "набирает текст", "скрыть печать"]
        case 1754: return ["stop background audio", "battery", "пауза музыки", "батарея"]
        case 1773: return ["stories row", "hide stories", "спрятать истории", "сторис"]
        case 1774: return ["archive row", "скрытая папка", "архив"]
        case 1827: return ["reply later", "read later", "saved messages", "ответить позже", "на потом", "сохранить сообщение"]
        case 1913, 2381: return ["low battery", "energy saving", "less animation", "battery saver", "экономия батареи", "энергосбережение", "нагрев", "меньше анимаций"]
        case 2304: return ["translate draft", "translation before send", "перевести черновик", "перевод сообщения"]
        default: return []
        }
    }
}
