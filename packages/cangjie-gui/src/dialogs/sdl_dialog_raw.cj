package cui.dialogs

@C
internal struct SdlDialogFileFilter {
    var name = CString(CPointer<UInt8>())
    var pattern = CString(CPointer<UInt8>())
}

// P5：文件选择走系统 picker 桥（filedlg_req.txt / filedlg_result.txt），不再调用 SDL 对话框。
