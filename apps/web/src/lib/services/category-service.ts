import { apiClient } from '@/lib/api';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { clearHomeRandomRecommendationsCache } from '@/lib/utils/home-random-cache';
import { isSuccessResponse, extractApiError, normalizeArrayResponse } from '@/lib/utils/api-utils';

export interface Category {
  id: number;
  catid: string;
  name: string;
  scan_path: string;
  description: string;
  icon: string;
  sort_order: number;
  enabled: boolean;
  plugins: string[];
  // Generated category cover image asset id (assets.id), computed by backend.
  cover_asset_id?: number;
  archive_count: number;
  created_at: string;
  updated_at: string;
}

export interface CategoryCreateRequest {
  name: string;
  scan_path: string;
  description?: string;
  icon?: string;
  sort_order?: number;
  enabled?: boolean;
  plugins?: string[];
}

export interface CategoryUpdateRequest {
  name?: string;
  scan_path?: string;
  description?: string;
  icon?: string;
  sort_order?: number;
  enabled?: boolean;
  plugins?: string[];
}

interface CategoryResponse {
  operation: string;
  data: Category | Category[];
  error?: string;
  message?: string;
  success: number;
}

export class CategoryService {
  private static baseUrl = '/api/categories';

  private static notifyCategoriesChanged(): void {
    clearHomeRandomRecommendationsCache();
    appEvents.emit(AppEvents.CATEGORIES_CHANGED);
  }

  /**
   * Get all enabled categories (user-facing; disabled categories are not returned)
   */
  static async getAllCategories(): Promise<Category[]> {
    const response = await apiClient.get<CategoryResponse>(this.baseUrl);
    if (isSuccessResponse(response.data.success)) {
      return normalizeArrayResponse(response.data.data);
    }
    return [];
  }

  /**
   * Get all categories including disabled ones (admin only)
   */
  static async getAllCategoriesAdmin(): Promise<Category[]> {
    const response = await apiClient.get<CategoryResponse>('/api/admin/categories');
    if (isSuccessResponse(response.data.success)) {
      return normalizeArrayResponse(response.data.data);
    }
    return [];
  }

  /**
   * Create a new category
   */
  static async createCategory(data: CategoryCreateRequest): Promise<{ success: boolean; category?: Category; error?: string }> {
    try {
      const response = await apiClient.post<CategoryResponse>(this.baseUrl, data);
      if (isSuccessResponse(response.data.success)) {
        this.notifyCategoriesChanged();
        return { success: true, category: normalizeArrayResponse(response.data.data)[0] };
      }
      return { success: false, error: response.data.error || response.data.message || 'Failed to create category' };
    } catch (error: unknown) {
      return { success: false, error: extractApiError(error, 'Failed to create category') };
    }
  }

  /**
   * Update category
   */
  static async updateCategory(catid: string, data: CategoryUpdateRequest): Promise<{ success: boolean; error?: string }> {
    try {
      const response = await apiClient.put<{ success: number; error?: string; message?: string }>(`${this.baseUrl}/${catid}`, data);
      const success = isSuccessResponse(response.data.success);
      if (success) this.notifyCategoriesChanged();
      return {
        success,
        error: response.data.error || response.data.message
      };
    } catch (error: unknown) {
      return { success: false, error: extractApiError(error, 'Failed to update category') };
    }
  }

  /**
   * Delete category
   */
  static async deleteCategory(catid: string): Promise<{ success: boolean; error?: string }> {
    try {
      const response = await apiClient.delete<{ success: number; error?: string; message?: string }>(`${this.baseUrl}/${catid}`);
      const success = isSuccessResponse(response.data.success);
      if (success) this.notifyCategoriesChanged();
      return { success, error: response.data.error || response.data.message };
    } catch (error: unknown) {
      return { success: false, error: extractApiError(error, 'Failed to delete category') };
    }
  }

  /**
   * Trigger media library scan
   */
  static async scanMediaLibrary(): Promise<{ success: boolean; task_id?: number; error?: string }> {
    try {
      const response = await apiClient.post<{ success: number; task_id?: number; error?: string; message?: string }>(
        `${this.baseUrl}/scan`
      );
      return {
        success: isSuccessResponse(response.data.success),
        task_id: response.data.task_id,
        error: response.data.error || response.data.message
      };
    } catch (error: unknown) {
      return { success: false, error: extractApiError(error, 'Failed to trigger media library scan') };
    }
  }

  /**
   * Trigger category scan
   */
  static async scanCategory(catid: string): Promise<{ success: boolean; task_id?: number; error?: string }> {
    try {
      const response = await apiClient.post<{ success: number; task_id?: number; error?: string; message?: string }>(
        `${this.baseUrl}/${catid}/scan`
      );
      return {
        success: isSuccessResponse(response.data.success),
        task_id: response.data.task_id,
        error: response.data.error || response.data.message
      };
    } catch (error: unknown) {
      return { success: false, error: extractApiError(error, 'Failed to trigger scan') };
    }
  }
}
