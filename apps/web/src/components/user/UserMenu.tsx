/**
 * UserMenu组件 - 使用UnifiedMenu实现
 * 统一桌面端和移动端的菜单实现
 * @module UserMenu
 */

import { createSignal, Show } from "solid-js";
import { useNavigate } from '@solidjs/router';
import { useLanguage } from "@/contexts/LanguageContext";
import { Button } from "@/components/ui/button";
import { Avatar, AvatarFallback, AvatarImage } from "@/components/ui/avatar";
import { Upload, User, Settings, LogOut, BookOpen } from '@lucide/solid';
import { UploadDrawer } from "@/components/upload/UploadDrawer";
import { useAuth } from "@/contexts/AuthContext";
import { appEvents, AppEvents } from "@/lib/utils/events";
import { UnifiedMenu, type MenuItem } from "@/components/ui/unified-menu";

export function UserMenu() {
  const { t } = useLanguage();
  const navigate = useNavigate();
  const auth = useAuth();
  const [uploadDialogOpen, setUploadDialogOpen] = createSignal(false);

  const handleUploadComplete = (archiveId: string) => {
    appEvents.emit(AppEvents.UPLOAD_COMPLETED, archiveId);
  };

  const openUpload = () => {
    setUploadDialogOpen(true);
  };

  const goto = (href: string) => {
    navigate(href);
  };

  const userMenuItems = (): MenuItem[] => [
    {
      id: "upload",
      label: t("upload.title"),
      icon: Upload,
      onClick: openUpload,
    },
    {
      id: "library",
      label: t("navigation.library"),
      icon: BookOpen,
      onClick: () => goto("/library?tab=favorites"),
    },
    {
      id: "settings",
      label: t("user.settings"),
      icon: Settings,
      onClick: () => goto("/settings"),
    },
    {
      id: "logout",
      label: t("user.logout"),
      icon: LogOut,
      danger: true,
      separator: true,
      onClick: auth.logout,
    },
  ];

  const handleSelect = (id: string) => {
    switch (id) {
      case "upload":
        openUpload();
        break;
      case "library":
        goto("/library?tab=favorites");
        break;
      case "settings":
        goto("/settings");
        break;
      case "logout":
        auth.logout();
        break;
    }
  };

  return (
    <Show when={auth.token}>
      <UnifiedMenu
        items={userMenuItems()}
        trigger="click"
        align="end"
        width={224}
        title={auth.user?.username || t("user.menu")}
        subtitle={t("user.loggedIn")}
        onSelect={handleSelect}
        triggerElement={
          <Button
            variant="ghost"
            class="relative h-10 w-10 rounded-full"
            aria-label={auth.user?.username || t("user.menu")}
            title={auth.user?.username || t("user.menu")}
          >
            <Avatar class="h-10 w-10">
              <AvatarImage
                src={auth.user?.avatarAssetId ? '/api/assets/' + auth.user.avatarAssetId : ""}
                alt={t("user.menu")}
              />
              <AvatarFallback>
                <User class="h-5 w-5" />
              </AvatarFallback>
            </Avatar>
          </Button>
        }
      />

      <UploadDrawer
        open={uploadDialogOpen()}
        onOpenChange={setUploadDialogOpen}
        onUploadComplete={handleUploadComplete}
      />
    </Show>
  );
}
