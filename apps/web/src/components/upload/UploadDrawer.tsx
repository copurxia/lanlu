import { createEffect, createMemo, createSignal, For, Show } from "solid-js"
import { useLanguage } from "@/contexts/LanguageContext"
import { useToast } from "@/hooks/use-toast"
import { Button } from "@/components/ui/button"
import { Label } from "@/components/ui/label"
import { Textarea } from "@/components/ui/textarea"
import { Sheet, SheetContent, SheetHeader, SheetTitle, SheetTrigger } from "@/components/ui/sheet"
import { Progress } from "@/components/ui/progress"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { ArchiveService, DownloadProgressCallback } from "@/lib/services/archive-service"
import { CategoryService, type Category } from "@/lib/services/category-service"
import { Upload, FileText, X, CheckCircle, AlertCircle, Plus, Download, FolderOpen, RefreshCw } from '@lucide/solid'

interface UploadFile {
  id: string
  file: File
  progress: number
  status: "queued" | "uploading" | "success" | "error" | "fileExists"
  error?: string
}

interface DownloadTask {
  id: string
  url: string
  progress: number
  status: "downloading" | "success" | "error"
  error?: string
  message?: string
}

interface UploadDrawerProps {
  open?: boolean
  onOpenChange?: (open: boolean) => void
  onUploadComplete?: (archiveId: string) => void
  trigger?: any
}

export function UploadDrawer(props: UploadDrawerProps) {
  const { t } = useLanguage()
  const { error: showError } = useToast()
  const [internalOpen, setInternalOpen] = createSignal(false)
  const open = () => (props.open !== undefined ? props.open : internalOpen())
  const setOpen = (next: boolean) => {
    if (props.onOpenChange) {
      props.onOpenChange(next)
    } else {
      setInternalOpen(next)
    }
  }
  const [uploadFiles, setUploadFiles] = createSignal<UploadFile[]>([])
  const [downloadTasks, setDownloadTasks] = createSignal<DownloadTask[]>([])
  const [urlInput, setUrlInput] = createSignal("")
  const [isDragging, setIsDragging] = createSignal(false)
  let fileInputRef: HTMLInputElement | undefined
  const [categories, setCategories] = createSignal<Category[]>([])
  const [selectedCategoryId, setSelectedCategoryId] = createSignal<string>("")
  const [loadingCategories, setLoadingCategories] = createSignal(false)
  const [hasCompletedTasks, setHasCompletedTasks] = createSignal(false)
  const [expandedLogs, setExpandedLogs] = createSignal<Record<string, boolean>>({})
  const selectedCategoryInternalId = createMemo(() =>
    categories().find(cat => cat.catid === selectedCategoryId())?.id
  )

  const supportedFormats = [
    ".zip", ".rar", ".7z", ".tar", ".gz", ".pdf", ".epub", ".mobi", ".cbz", ".cbr",
    // 分卷归档入口文件
    ".001", ".z01", ".part1.rar", ".part01.rar", ".r00",
  ]

  const sortedUploadFiles = createMemo(() => {
    return [...uploadFiles()].sort((a, b) => {
      // "fileExists" 需要优先展示，便于用户尽快处理强制覆盖
      if (a.status === "fileExists" && b.status !== "fileExists") {
        return -1
      }
      if (a.status !== "fileExists" && b.status === "fileExists") {
        return 1
      }

      const aIsCompletedOrError = a.status === "success" || a.status === "error"
      const bIsCompletedOrError = b.status === "success" || b.status === "error"

      if (aIsCompletedOrError !== bIsCompletedOrError) {
        return aIsCompletedOrError ? 1 : -1
      }

      if (a.progress !== b.progress) {
        return b.progress - a.progress
      }

      return 0
    })
  })

  const uploadStatusCounts = createMemo(() => {
    return uploadFiles().reduce((counts, file) => {
      if (file.status === "success") {
        counts.success += 1
      }
      if (file.status === "error" || file.status === "fileExists") {
        counts.failed += 1
      }
      counts.total += 1
      return counts
    }, {
      success: 0,
      failed: 0,
      total: 0
    })
  })

  const sortedDownloadTasks = createMemo(() => {
    return [...downloadTasks()].sort((a, b) => {
      const aIsCompletedOrError = a.status === "success" || a.status === "error"
      const bIsCompletedOrError = b.status === "success" || b.status === "error"

      if (aIsCompletedOrError !== bIsCompletedOrError) {
        return aIsCompletedOrError ? 1 : -1
      }

      if (a.progress !== b.progress) {
        return b.progress - a.progress
      }

      return 0
    })
  })

  // 加载分类列表
  createEffect(
    () => open(),
    (isOpen) => {
      if (!isOpen) return
      const loadCategories = async () => {
        try {
          setLoadingCategories(true)
          const cats = await CategoryService.getAllCategories()
          const enabledCats = cats.filter(cat => cat.enabled)
          setCategories(enabledCats)
          // 如果有可用的分类且当前未选择，自动选择第一个
          if (enabledCats.length > 0) {
            setSelectedCategoryId((prev) => prev || enabledCats[0].catid)
          }
        } catch (error) {
          console.error("Failed to load categories:", error)
        } finally {
          setLoadingCategories(false)
        }
      }

      void loadCategories()
    }
  )

  const startUpload = async (uploadFile: UploadFile, overwrite: boolean = false) => {
    const categoryId = selectedCategoryInternalId()
    try {
      const result = await ArchiveService.uploadArchiveWithChunks(uploadFile.file, {
        title: uploadFile.file.name.replace(/\.[^/.]+$/, ""),
        categoryId,
        overwrite
      }, {
        onProgress: (progress) => {
          setUploadFiles(prev => prev.map(f =>
            f.id === uploadFile.id ? { ...f, progress } : f
          ))
        },
        onStatusChange: (stage) => {
          setUploadFiles(prev => prev.map(f => {
            if (f.id !== uploadFile.id) {
              return f
            }
            if (stage === "queued") {
              return { ...f, status: "queued", progress: 0 }
            }
            return { ...f, status: "uploading" }
          }))
        },
        onChunkComplete: () => {
          // Chunk upload progress callback
        },
        onError: (error, chunkIndex) => {
          console.error(`文件 ${uploadFile.id} 分片上传错误:`, error, chunkIndex)
        }
      })

      setUploadFiles(prev => prev.map(f => {
        if (f.id === uploadFile.id) {
          if (result.success && result.taskId) {
            return { ...f, progress: 100, status: "success" }
          } else if (result.fileExists) {
            // 文件已存在，显示强制上传按钮
            return { ...f, status: "fileExists", error: result.error || t("upload.fileExists", { name: uploadFile.file.name }) }
          } else {
            return { ...f, status: "error", error: result.error || t("upload.uploadFailed") }
          }
        }
        return f
      }))
      if (result.success && result.taskId) {
        setHasCompletedTasks(true)
      }
    } catch {
      setUploadFiles(prev => prev.map(f =>
        f.id === uploadFile.id ? { ...f, status: "error", error: t("upload.uploadFailed") } : f
      ))
    }
  }

  const handleFileSelect = (files: FileList | null) => {
    if (!files) return

    // 检查是否已选择分类
    if (!selectedCategoryId()) {
      showError(t("upload.categoryRequired"))
      return
    }
    if (!selectedCategoryInternalId()) {
      showError(t("upload.invalidCategory"))
      return
    }

    Array.from(files).forEach(file => {
      const fileName = file.name.toLowerCase()
      // 先用完整文件名后缀匹配（支持多段扩展名如 .zip.part.001）
      const fullMatch = supportedFormats.some(ext => fileName.endsWith(ext))
      // 再用最后一段扩展名匹配（单段如 .zip .rar）
      const lastExt = fileName.split(".").pop() || ""
      const extMatch = supportedFormats.includes("." + lastExt)
      // 分卷后缀（.001-.999, .z01-.z99, .r00-.r99）
      const volumeMatch = /\.(?:\d{2,3}|z\d{2}|r\d{2})$/.test(fileName)
      if (fullMatch || extMatch || volumeMatch) {
        const uploadFile: UploadFile = {
          id: Math.random().toString(36).substr(2, 9),
          file,
          progress: 0,
          status: "queued"
        }
        setUploadFiles(prev => [...prev, uploadFile])
        // 立即开始上传
        void startUpload(uploadFile)
      } else {
        showError(t("upload.unsupportedFormat", { format: lastExt ? "." + lastExt : file.name }))
      }
    })
  }

  // 强制上传（覆盖已存在的文件）
  const forceUpload = (uploadFile: UploadFile) => {
    // 重置状态为排队中
    setUploadFiles(prev => prev.map(f =>
      f.id === uploadFile.id ? { ...f, status: "queued", progress: 0, error: undefined } : f
    ))
    // 以 overwrite=true 重新上传
    void startUpload(uploadFile, true)
  }

  const handleFileInputChange = (event: Event) => {
    const input = event.currentTarget as HTMLInputElement
    handleFileSelect(input.files)
    if (fileInputRef) {
      fileInputRef.value = ""
    }
  }

  const handleDragOver = (event: DragEvent) => {
    event.preventDefault()
    event.stopPropagation()
    setIsDragging(true)
  }

  const handleDragLeave = (event: DragEvent) => {
    event.preventDefault()
    event.stopPropagation()
    setIsDragging(false)
  }

  const handleDrop = (event: DragEvent) => {
    event.preventDefault()
    event.stopPropagation()
    setIsDragging(false)

    handleFileSelect(event.dataTransfer?.files ?? null)
  }

  const removeFile = (id: string) => {
    setUploadFiles(prev => prev.filter(file => file.id !== id))
  }

  const removeDownloadTask = (id: string) => {
    setDownloadTasks(prev => prev.filter(task => task.id !== id))
  }

  const startDownload = async (url: string) => {
    // 检查是否已选择分类
    if (!selectedCategoryId()) {
      showError(t("upload.categoryRequired"))
      return
    }
    const categoryId = selectedCategoryInternalId()
    if (!categoryId) {
      showError(t("upload.invalidCategory"))
      return
    }

    const task: DownloadTask = {
      id: Math.random().toString(36).substr(2, 9),
      url,
      progress: 0,
      status: "downloading"
    }
    setDownloadTasks(prev => [...prev, task])

    try {
      const callbacks: DownloadProgressCallback = {
        onProgress: (progress) => {
          setDownloadTasks(prev => prev.map(t =>
            t.id === task.id ? { ...t, progress } : t
          ))
        },
        onTaskUpdate: (taskUpdate) => {
          setDownloadTasks(prev => prev.map(t =>
            t.id === task.id ? { ...t, message: taskUpdate.message, progress: taskUpdate.progress } : t
          ))
        },
        onComplete: (result) => {
          if (result.success) {
            setDownloadTasks(prev => prev.map(t =>
              t.id === task.id ? { ...t, status: "success", progress: 100 } : t
            ))
            setHasCompletedTasks(true)
          } else {
            setDownloadTasks(prev => prev.map(t =>
              t.id === task.id ? { ...t, status: "error", error: result.error || "下载失败" } : t
            ))
          }
        },
        onError: (error) => {
          setDownloadTasks(prev => prev.map(t =>
            t.id === task.id ? { ...t, status: "error", error } : t
          ))
        }
      }

      await ArchiveService.downloadFromUrl(url, { categoryId }, callbacks)
    } catch {
      setDownloadTasks(prev => prev.map(t =>
        t.id === task.id ? { ...t, status: "error", error: "下载失败" } : t
      ))
    }
  }

  const handleAddDownloadUrls = () => {
    const urlLines = urlInput().split('\n').filter(url => url.trim()).map(url => url.trim())
    urlLines.forEach(url => {
      void startDownload(url)
    })
    setUrlInput("")
  }

  const clearAll = () => {
    setUploadFiles([])
    setDownloadTasks([])
    setSelectedCategoryId("")
  }

  const hasActiveTransfers = () => {
    const uploadingFiles = uploadFiles().filter(file => file.status === "uploading" || file.status === "queued")
    const downloadingTasks = downloadTasks().filter(task => task.status === "downloading")
    return uploadingFiles.length > 0 || downloadingTasks.length > 0
  }

  const closeDrawerAndRefresh = () => {
    if (hasCompletedTasks()) {
      props.onUploadComplete?.("")
      setHasCompletedTasks(false)
    }
    setOpen(false)
    clearAll()
  }

  const handleSheetOpenChange = (nextOpen: boolean) => {
    if (!nextOpen) {
      if (hasActiveTransfers()) {
        return
      }
      closeDrawerAndRefresh()
      return
    }
    setOpen(true)
  }

  return (
    <Sheet open={open()} onOpenChange={handleSheetOpenChange}>
      {props.trigger && <SheetTrigger asChild>{props.trigger}</SheetTrigger>}
      <SheetContent
        side="right"
        class="w-full sm:w-[600px] md:w-[700px] lg:w-[900px] xl:w-[1200px] overflow-y-auto flex flex-col"
      >
        <SheetHeader>
          <SheetTitle>{t("upload.title")}</SheetTitle>
        </SheetHeader>

        <div class="flex-1 mt-6 min-h-0">
          <Tabs defaultValue="upload" class="w-full h-full flex flex-col">
            <TabsList class="grid w-full grid-cols-2">
              <TabsTrigger value="upload" class="flex items-center space-x-2">
                <Upload class="h-4 w-4" />
                <span>{t("upload.tabs.upload") || "上传档案"}</span>
              </TabsTrigger>
              <TabsTrigger value="download" class="flex items-center space-x-2">
                <Download class="h-4 w-4" />
                <span>{t("upload.tabs.download") || "在线下载"}</span>
              </TabsTrigger>
            </TabsList>

            {/* 上传档案标签页 */}
            <TabsContent value="upload" class="flex-1 overflow-y-auto mt-6 space-y-6">
              {/* 分类选择 */}
              <div class="space-y-2">
                <Label for="category-select">{t("upload.categoryLabel")}</Label>
                <Select value={selectedCategoryId()} onValueChange={setSelectedCategoryId}>
                  <SelectTrigger id="category-select">
                    <SelectValue placeholder={t("upload.categorySelectPlaceholder")} />
                  </SelectTrigger>
                  <SelectContent>
                    {loadingCategories() ? (
                      <SelectItem value="loading" disabled>{t("common.loading")}</SelectItem>
                    ) : categories().length === 0 ? (
                      <SelectItem value="no-categories" disabled>{t("upload.noCategories")}</SelectItem>
                    ) : (
                      <For each={categories()}>
                        {(category) => (
                          <SelectItem value={category.catid}>
                            <div class="flex items-center gap-2">
                              <FolderOpen class="h-4 w-4" />
                              <span>{category.name}</span>
                            </div>
                          </SelectItem>
                        )}
                      </For>
                    )}
                  </SelectContent>
                </Select>
                <p class="text-xs text-muted-foreground">
                  {t("upload.categoryHint") || "请选择要上传档案的目标分类"}
                </p>
              </div>

              {/* File Upload Area */}
              <div
                class={`border-2 border-dashed rounded-lg p-6 text-center transition-colors ${
                  isDragging() ? "border-primary bg-primary/5" : "border-gray-300 hover:border-gray-400"
                }`}
                onDragOver={handleDragOver}
                onDragLeave={handleDragLeave}
                onDrop={handleDrop}
              >
                <div class="space-y-2">
                  <Upload class="mx-auto h-12 w-12 text-gray-400" />
                  <p class="text-lg font-medium">{t("upload.dragOrClick")}</p>
                  <p class="text-sm text-gray-500">
                    {t("upload.supportedFormats")}: {supportedFormats.join(", ")}
                  </p>
                  <Button
                    variant="outline"
                    onClick={() => fileInputRef?.click()}
                  >
                    <Plus class="mr-2 h-4 w-4" />
                    {t("upload.browse")}
                  </Button>
                </div>
                <input
                  ref={(el) => { fileInputRef = el }}
                  type="file"
                  class="hidden"
                  accept={supportedFormats.join(',')}
                  onChange={handleFileInputChange}
                  multiple
                />
              </div>

              {/* Upload List */}
              <Show when={uploadFiles().length > 0}>
                <div class="space-y-4">
                  <div class="flex items-center justify-between gap-3">
                    <div class="flex items-center gap-2">
                      <h3 class="text-lg font-medium">{t("upload.fileList")}</h3>
                      <span class="text-sm text-muted-foreground whitespace-nowrap">
                        （{uploadStatusCounts().success}/{uploadStatusCounts().failed}/{uploadStatusCounts().total}）
                      </span>
                    </div>
                    <div class="flex items-center gap-2">
                      {uploadFiles().some(file => file.status === "success") && (
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => {
                            setUploadFiles(prev => prev.filter(file => file.status !== "success"))
                          }}
                        >
                          {t("upload.clearCompleted")}
                        </Button>
                      )}
                      {uploadFiles().length > 0 && (
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => {
                            setUploadFiles([])
                          }}
                        >
                          {t("upload.clearAll")}
                        </Button>
                      )}
                    </div>
                  </div>

                  <div class="max-h-[60vh] overflow-y-auto pr-2 space-y-4">
                    <For each={sortedUploadFiles()}>
                      {(uploadFile) => (
                        <div class="border rounded-lg p-4 space-y-3">
                          {/* File Header */}
                          <div class="flex items-center justify-between">
                            <div class="flex items-center space-x-2 flex-1 min-w-0">
                              <FileText class="h-5 w-5 text-primary shrink-0" />
                              <span class="font-medium truncate">{uploadFile.file.name}</span>
                              <span class="text-sm text-gray-500 shrink-0">
                                ({(uploadFile.file.size / 1024 / 1024).toFixed(2)} MB)
                              </span>
                            </div>
                            <div class="flex items-center space-x-2">
                              {uploadFile.status === "success" && (
                                <span class="inline-flex items-center gap-1 text-xs font-medium text-green-600">
                                  <CheckCircle class="h-5 w-5 text-green-600" />
                                  <span class="hidden sm:inline">{t("upload.success")}</span>
                                </span>
                              )}
                              {uploadFile.status === "error" && (
                                <AlertCircle class="h-5 w-5 text-red-600" />
                              )}
                              {uploadFile.status === "fileExists" && (
                                <AlertCircle class="h-5 w-5 text-amber-500" />
                              )}
                              <Button
                                variant="ghost"
                                size="sm"
                                onClick={() => removeFile(uploadFile.id)}
                                disabled={uploadFile.status === "uploading" || uploadFile.status === "queued"}
                                class="h-8 w-8 p-0"
                              >
                                <X class="h-4 w-4" />
                              </Button>
                            </div>
                          </div>

                          {/* Progress Bar */}
                          {(uploadFile.status === "uploading" || uploadFile.status === "queued") && (
                            <div class="space-y-2">
                              <div class="flex justify-between text-sm">
                                <span>{uploadFile.status === "queued" ? t("upload.pending") : t("upload.uploading")}</span>
                                <span>{uploadFile.progress}%</span>
                              </div>
                              <Progress value={uploadFile.progress} class="w-full" />
                            </div>
                          )}

                          {/* Error Message */}
                          {uploadFile.status === "error" && uploadFile.error && (
                            <div class="text-sm text-red-600">{uploadFile.error}</div>
                          )}

                          {/* File Exists - 显示强制上传按钮 */}
                          {uploadFile.status === "fileExists" && (
                            <div class="flex items-center justify-between">
                              <div class="text-sm text-amber-600">{uploadFile.error}</div>
                              <Button
                                variant="outline"
                                size="sm"
                                onClick={() => forceUpload(uploadFile)}
                                class="ml-2"
                              >
                                <RefreshCw class="mr-1 h-3 w-3" />
                                {t("upload.forceOverwrite")}
                              </Button>
                            </div>
                          )}
                        </div>
                      )}
                    </For>
                  </div>
                </div>
              </Show>
            </TabsContent>

            {/* 在线下载标签页 */}
            <TabsContent value="download" class="flex-1 overflow-y-auto mt-6 space-y-6">
              {/* 分类选择 */}
              <div class="space-y-2">
                <Label for="download-category-select">{t("upload.categoryLabel")}</Label>
                <Select value={selectedCategoryId()} onValueChange={setSelectedCategoryId}>
                  <SelectTrigger id="download-category-select">
                    <SelectValue placeholder={t("upload.categorySelectPlaceholder")} />
                  </SelectTrigger>
                  <SelectContent>
                    {loadingCategories() ? (
                      <SelectItem value="loading" disabled>{t("common.loading")}</SelectItem>
                    ) : categories().length === 0 ? (
                      <SelectItem value="no-categories" disabled>{t("upload.noCategories")}</SelectItem>
                    ) : (
                      <For each={categories()}>
                        {(category) => (
                          <SelectItem value={category.catid}>
                            <div class="flex items-center gap-2">
                              <FolderOpen class="h-4 w-4" />
                              <span>{category.name}</span>
                            </div>
                          </SelectItem>
                        )}
                      </For>
                    )}
                  </SelectContent>
                </Select>
                <p class="text-xs text-muted-foreground">
                  {t("download.categoryHint") || "请选择要下载档案的目标分类"}
                </p>
              </div>

              <div class="space-y-4">
                <div>
                  <Label for="url-input">{t("download.urlInput") || "下载链接（每行一个）"}</Label>
                  <Textarea
                    id="url-input"
                    value={urlInput()}
                    onChange={(e: any) => setUrlInput(e.target.value)}
                    placeholder={t("download.urlPlaceholder") || "请输入下载链接，每行一个URL..."}
                    rows={6}
                    class="mt-2"
                  />
                </div>
                <Button
                  onClick={() => {
                    handleAddDownloadUrls()
                  }}
                  disabled={!urlInput().trim() || !selectedCategoryId()}
                  class="w-full"
                >
                  <Plus class="mr-2 h-4 w-4" />
                  {t("download.addUrls") || "添加下载任务"}
                </Button>
              </div>

              {/* Download List */}
              <Show when={downloadTasks().length > 0}>
                <div class="space-y-4">
                  <h3 class="text-lg font-medium">{t("download.taskList") || "下载任务列表"}</h3>

                  <div class="max-h-[60vh] overflow-y-auto pr-2 space-y-4">
                    <For each={sortedDownloadTasks()}>
                      {(task) => {
                        const logLines = () => {
                          const logFull = task.message || ''
                          return logFull ? logFull.split('\n') : []
                        }
                        const recentLogLines = () => logLines().slice(-80)
                        const hiddenLineCount = () => Math.max(0, logLines().length - recentLogLines().length)
                        const logPreview = () => recentLogLines().join('\n').trim()
                        const lastLogLine = () => {
                          const lines = logLines()
                          return [...lines].reverse().find(l => l.trim().length > 0) ?? lines[lines.length - 1] ?? ''
                        }
                        const isLogExpanded = () => expandedLogs()[task.id] ?? false

                        return (
                          <div class="border rounded-lg p-4 space-y-3">
                            {/* Task Header */}
                            <div class="flex items-center justify-between">
                              <div class="flex items-center space-x-2 flex-1 min-w-0">
                                <Download class="h-5 w-5 text-primary shrink-0" />
                                <span class="font-medium truncate">{task.url}</span>
                              </div>
                              <div class="flex items-center space-x-2">
                                {task.status === "success" && (
                                  <CheckCircle class="h-5 w-5 text-green-600" />
                                )}
                                {task.status === "error" && (
                                  <AlertCircle class="h-5 w-5 text-red-600" />
                                )}
                                <Button
                                  variant="ghost"
                                  size="sm"
                                  onClick={() => removeDownloadTask(task.id)}
                                  disabled={task.status === "downloading"}
                                  class="h-8 w-8 p-0"
                                >
                                  <X class="h-4 w-4" />
                                </Button>
                              </div>
                            </div>

                            {/* Progress Bar */}
                            {task.status === "downloading" && (
                              <div class="space-y-2">
                                <div class="flex justify-between text-sm">
                                  <span>{t("download.downloading") || "下载中"}</span>
                                  <span>{task.progress}%</span>
                                </div>
                                <Progress value={task.progress} class="w-full" />
                              </div>
                            )}

                            {/* Latest Log */}
                            {!!task.message && (
                              <div class="text-sm text-muted-foreground">
                                <strong>{t("settings.taskManagement.latestLog") || "最新日志"}:</strong> {lastLogLine().length > 160 ? `${lastLogLine().slice(0, 160)}…` : lastLogLine()}
                                <div class="mt-1 p-2 bg-gray-50 dark:bg-gray-800 rounded text-xs max-h-28 overflow-y-auto whitespace-pre-wrap">
                                  {isLogExpanded() ? (task.message || '') : logPreview()}
                                </div>
                                {hiddenLineCount() > 0 && (
                                  <div class="mt-2">
                                    <Button
                                      size="sm"
                                      variant="ghost"
                                      class="h-6 px-2 text-xs"
                                      onClick={() => setExpandedLogs(prev => ({ ...prev, [task.id]: !isLogExpanded() }))}
                                    >
                                      {isLogExpanded()
                                        ? (t("common.collapse") || "收起")
                                        : `${t("common.expand") || "展开"} (${hiddenLineCount()} lines hidden)`}
                                    </Button>
                                  </div>
                                )}
                              </div>
                            )}

                            {/* Error Message */}
                            {task.status === "error" && task.error && (
                              <div class="text-sm text-red-600">{task.error}</div>
                            )}
                          </div>
                        )
                      }}
                    </For>
                  </div>
                </div>
              </Show>
            </TabsContent>
          </Tabs>
        </div>
      </SheetContent>
    </Sheet>
  )
}
