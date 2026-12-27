#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <pthread.h>
/* in-memory + file-persisted KV with 2-byte column-family id prefix.
 *
 * 每个打开的 DB 实例有自己的路径 / KV 表 / 锁：设置库（主线程）与离线缓存
 * （启动预热线程）会同时打开，之前共用一个全局 g_path/g_kv，后打开的 load()
 * 会覆盖前一个实例的内存状态、save() 会把数据写到错误的文件，真机表现为
 * 重启后偶发"还没有服务器"（设置读空）以及缓存传到设置库。 */
typedef struct { unsigned char* k; unsigned kl; unsigned char* v; unsigned vl; } KV;

typedef struct DB {
    KV* kv;
    int n, cap;
    char path[1024];
    pthread_mutex_t mu;
} DB;

typedef struct CF {
    DB* db;
    unsigned id;
} CF;

/* 目录不存在时 fopen 会静默失败（KV 数据丢失）；先补建父目录。 */
static void mkdirs(const char* path){ char tmp[1024]; snprintf(tmp,sizeof tmp,"%s",path); for(char* q=tmp+1;*q;q++){ if(*q=='/'){ *q=0; mkdir(tmp,0777); *q='/'; } } }

static unsigned fnv(const char*s){ unsigned h=2166136261u; for(;*s;s++){h^=(unsigned char)*s;h*=16777619u;} unsigned id=h&0x7fffu; return id?id:1u; }
static CF* mkcf(DB* db, unsigned id){ CF* c=(CF*)malloc(sizeof(CF)); c->db=db; c->id=id; return c; }
static unsigned cfid(void* h){ if(h==NULL) return 0; return ((CF*)h)->id; }

/* effective key: 2-byte id (LE) + key */
static unsigned char* ek(unsigned id,const unsigned char*k,unsigned kl,unsigned* olen){ unsigned char* p=(unsigned char*)malloc(kl+2); p[0]=id&0xff; p[1]=(id>>8)&0xff; memcpy(p+2,k,kl); *olen=kl+2; return p; }

static void save_locked(DB* db){
    if(!db->path[0]) return;
    mkdirs(db->path);
    char tmp[1100];
    snprintf(tmp,sizeof tmp,"%s.tmp",db->path);
    FILE* f=fopen(tmp,"wb");
    if(!f) return;
    int ok = fwrite(&db->n,4,1,f)==1;
    for(int i=0;ok && i<db->n;i++){
        ok = fwrite(&db->kv[i].kl,4,1,f)==1 &&
             fwrite(db->kv[i].k,1,db->kv[i].kl,f)==db->kv[i].kl &&
             fwrite(&db->kv[i].vl,4,1,f)==1 &&
             (db->kv[i].vl==0 || fwrite(db->kv[i].v,1,db->kv[i].vl,f)==db->kv[i].vl);
    }
    fclose(f);
    if(ok) rename(tmp,db->path);
    else remove(tmp);
}

static void load_locked(DB* db){
    FILE* f=fopen(db->path,"rb");
    if(!f) return;
    int n=0;
    if(fread(&n,4,1,f)!=1 || n<0){ fclose(f); return; }
    for(int i=0;i<n;i++){
        unsigned kl,vl;
        if(fread(&kl,4,1,f)!=1) break;
        unsigned char* k=(unsigned char*)malloc(kl?kl:1);
        if(fread(k,1,kl,f)!=kl){ free(k); break; }
        if(fread(&vl,4,1,f)!=1){ free(k); break; }
        unsigned char* v=(unsigned char*)malloc(vl?vl:1);
        if(fread(v,1,vl,f)!=vl){ free(k); free(v); break; }
        if(db->n>=db->cap){ db->cap=db->cap?db->cap*2:16; db->kv=(KV*)realloc(db->kv,db->cap*sizeof(KV)); }
        db->kv[db->n].k=k; db->kv[db->n].kl=kl;
        db->kv[db->n].v=v; db->kv[db->n].vl=vl;
        db->n++;
    }
    fclose(f);
}

static int find_locked(DB* db,unsigned id,const unsigned char*k,unsigned kl){
    for(int i=0;i<db->n;i++){
        if(db->kv[i].kl!=kl+2) continue;
        if(db->kv[i].k[0]!=(id&0xff)||db->kv[i].k[1]!=((id>>8)&0xff)) continue;
        if(memcmp(db->kv[i].k+2,k,kl)==0) return i;
    }
    return -1;
}

static void setkv_locked(DB* db,unsigned id,const unsigned char*k,unsigned kl,const unsigned char*v,unsigned vl){
    int i=find_locked(db,id,k,kl);
    if(i<0){
        if(db->n>=db->cap){ db->cap=db->cap?db->cap*2:16; db->kv=(KV*)realloc(db->kv,db->cap*sizeof(KV)); }
        i=db->n++;
        unsigned el;
        unsigned char* kk=ek(id,k,kl,&el);
        db->kv[i].k=kk; db->kv[i].kl=el;
    } else {
        free(db->kv[i].v);
    }
    db->kv[i].v=(unsigned char*)malloc(vl?vl:1);
    db->kv[i].vl=vl;
    memcpy(db->kv[i].v,v,vl);
}

static void delkv_locked(DB* db,unsigned id,const unsigned char*k,unsigned kl){
    int i=find_locked(db,id,k,kl);
    if(i<0) return;
    free(db->kv[i].k);
    free(db->kv[i].v);
    db->kv[i]=db->kv[db->n-1];
    db->n--;
}

static int cmpk(const unsigned char*a,unsigned al,const unsigned char*b,unsigned bl){
    unsigned m=al<bl?al:bl;
    int c=memcmp(a,b,m);
    if(c) return c;
    return (int)al-(int)bl;
}

/* 删除 [start,end) 半开区间内的全部 key（可按列族 id 过滤）。
 * OHOS 桥接此前是空桩，导致 writebatch_delete_range 不生效：
 * 查询快照 replace 时旧 rank 成员残留，与新一轮成员叠加出重复条目。 */
static void delrange_locked(DB* db,unsigned id,const unsigned char*start,unsigned sl,const unsigned char*end,unsigned el){
    int w=0;
    for(int i=0;i<db->n;i++){
        KV* e=&db->kv[i];
        int inrange=0;
        if(e->kl>=2 && e->k[0]==(id&0xff) && e->k[1]==((id>>8)&0xff)){
            unsigned kl=e->kl-2;
            if(cmpk(e->k+2,kl,start,sl)>=0 && cmpk(e->k+2,kl,end,el)<0) inrange=1;
        }
        if(inrange){ free(e->k); free(e->v); }
        else { if(w!=i) db->kv[w]=*e; w++; }
    }
    db->n=w;
}

static void* copy_val_locked(DB* db,int i,unsigned* vallen){
    unsigned char* r=(unsigned char*)malloc(db->kv[i].vl?db->kv[i].vl:1);
    memcpy(r,db->kv[i].v,db->kv[i].vl);
    if(vallen)*vallen=db->kv[i].vl;
    return r;
}

void* rocksdb_open_column_families(void* o,const char* n,int num,void* names,void* cfopts,void* handles,void* err){
    (void)o;(void)cfopts;
    if(err)*(void**)err=0;
    if(n==NULL) return NULL;
    DB* db=(DB*)calloc(1,sizeof(DB));
    if(db==NULL) return NULL;
    pthread_mutex_init(&db->mu,NULL);
    snprintf(db->path,sizeof db->path,"%s/lanlu_kv.bin",n);
    pthread_mutex_lock(&db->mu);
    load_locked(db);
    pthread_mutex_unlock(&db->mu);
    char** nm=(char**)names;
    void** h=(void**)handles;
    if(h) for(int i=0;i<num;i++) h[i]=mkcf(db, nm&&nm[i]?fnv(nm[i]):1u);
    return db;
}

void* rocksdb_create_column_family(void* db,void* o,const char* n,void* err){
    (void)o;
    if(err)*(void**)err=0;
    return mkcf((DB*)db, n&&*n?fnv(n):1u);
}
void rocksdb_drop_column_family(void* db,void* h,void* err){ (void)db;(void)h; if(err)*(void**)err=0; }
void rocksdb_column_family_handle_destroy(void* h){ free(h); }

static unsigned char* get_common(DB* db,unsigned id,const char* k,unsigned kl,unsigned* vallen,void* err){
    if(err)*(void**)err=0;
    if(db==NULL){ if(vallen)*vallen=0; return NULL; }
    pthread_mutex_lock(&db->mu);
    int i=find_locked(db,id,(const unsigned char*)k,kl);
    unsigned char* r = i<0 ? NULL : (unsigned char*)copy_val_locked(db,i,vallen);
    if(i<0 && vallen)*vallen=0;
    pthread_mutex_unlock(&db->mu);
    return r;
}
static void put_common(DB* db,unsigned id,const char* k,unsigned kl,const char* v,unsigned vl,void* err){
    if(err)*(void**)err=0;
    if(db==NULL) return;
    pthread_mutex_lock(&db->mu);
    setkv_locked(db,id,(const unsigned char*)k,kl,(const unsigned char*)v,vl);
    save_locked(db);
    pthread_mutex_unlock(&db->mu);
}
static void del_common(DB* db,unsigned id,const char* k,unsigned kl,void* err){
    if(err)*(void**)err=0;
    if(db==NULL) return;
    pthread_mutex_lock(&db->mu);
    delkv_locked(db,id,(const unsigned char*)k,kl);
    save_locked(db);
    pthread_mutex_unlock(&db->mu);
}

unsigned char* rocksdb_get(void* db,void* o,const char* k,unsigned kl,unsigned* vallen,void* err){
    (void)o; return get_common((DB*)db,0,k,kl,vallen,err);
}
unsigned char* rocksdb_get_cf(void* db,void* o,void* cf,const char* k,unsigned kl,unsigned* vallen,void* err){
    (void)o; return get_common((DB*)db,cfid(cf),k,kl,vallen,err);
}
void rocksdb_put(void* db,void* o,const char* k,unsigned kl,const char* v,unsigned vl,void* err){
    (void)o; put_common((DB*)db,0,k,kl,v,vl,err);
}
void rocksdb_put_cf(void* db,void* o,void* cf,const char* k,unsigned kl,const char* v,unsigned vl,void* err){
    (void)o; put_common((DB*)db,cfid(cf),k,kl,v,vl,err);
}
void rocksdb_merge(void* db,void* o,const char* k,unsigned kl,const char* v,unsigned vl,void* err){ rocksdb_put(db,o,k,kl,v,vl,err); }
void rocksdb_merge_cf(void* db,void* o,void* cf,const char* k,unsigned kl,const char* v,unsigned vl,void* err){ rocksdb_put_cf(db,o,cf,k,kl,v,vl,err); }
void rocksdb_delete(void* db,void* o,const char* k,unsigned kl,void* err){ (void)o; del_common((DB*)db,0,k,kl,err); }
void rocksdb_delete_cf(void* db,void* o,void* cf,const char* k,unsigned kl,void* err){ (void)o; del_common((DB*)db,cfid(cf),k,kl,err); }

typedef struct BOP { int op; unsigned id; unsigned char*k; unsigned kl; unsigned char*v; unsigned vl; } BOP;
typedef struct { BOP* a; int n,c; } BATCH;
void* rocksdb_writebatch_create(){ return calloc(1,sizeof(BATCH)); }
void rocksdb_writebatch_destroy(void* p){ BATCH* b=(BATCH*)p; if(!b)return; for(int i=0;i<b->n;i++){free(b->a[i].k); free(b->a[i].v);} free(b->a); free(b); }
static void badd(void* p,int op,unsigned id,const char*k,unsigned kl,const char*v,unsigned vl){
    BATCH* b=(BATCH*)p; if(!b)return;
    if(b->n>=b->c){b->c=b->c?b->c*2:8; b->a=(BOP*)realloc(b->a,b->c*sizeof(BOP));}
    BOP*e=&b->a[b->n++]; e->op=op; e->id=id; e->kl=kl;
    e->k=(unsigned char*)malloc(kl?kl:1); memcpy(e->k,k,kl);
    e->vl=vl; e->v=(unsigned char*)malloc(vl?vl:1); if(v)memcpy(e->v,v,vl);
}
void rocksdb_writebatch_put(void* p,const char*k,unsigned kl,const char*v,unsigned vl){ badd(p,1,0,k,kl,v,vl); }
void rocksdb_writebatch_put_cf(void* p,void* cf,const char*k,unsigned kl,const char*v,unsigned vl){ badd(p,1,cfid(cf),k,kl,v,vl); }
void rocksdb_writebatch_merge(void* p,const char*k,unsigned kl,const char*v,unsigned vl){ badd(p,1,0,k,kl,v,vl); }
void rocksdb_writebatch_delete(void* p,const char*k,unsigned kl){ badd(p,0,0,k,kl,0,0); }
void rocksdb_writebatch_delete_cf(void* p,void* cf,const char*k,unsigned kl){ badd(p,0,cfid(cf),k,kl,0,0); }
void rocksdb_writebatch_delete_range(void* p,const char* s,unsigned sl,const char* e,unsigned el){ badd(p,2,0,s,sl,e,el); }
void rocksdb_writebatch_delete_range_cf(void* p,void* cf,const char* s,unsigned sl,const char* e,unsigned el){ badd(p,2,cfid(cf),s,sl,e,el); }
void rocksdb_writebatch_clear(void* p){ BATCH* b=(BATCH*)p; if(!b)return; for(int i=0;i<b->n;i++){free(b->a[i].k);free(b->a[i].v);} b->n=0; }
void rocksdb_write(void* db,void* o,void* p,void* err){
    (void)o; if(err)*(void**)err=0;
    DB* d=(DB*)db; BATCH* b=(BATCH*)p;
    if(!d || !b || b->n<=0) return;
    pthread_mutex_lock(&d->mu);
    for(int i=0;i<b->n;i++){
        if(b->a[i].op==2) delrange_locked(d,b->a[i].id,b->a[i].k,b->a[i].kl,b->a[i].v,b->a[i].vl);
        else if(b->a[i].op==0) delkv_locked(d,b->a[i].id,b->a[i].k,b->a[i].kl);
        else setkv_locked(d,b->a[i].id,b->a[i].k,b->a[i].kl,b->a[i].v,b->a[i].vl);
    }
    save_locked(d);
    pthread_mutex_unlock(&d->mu);
}

/* ---- iterator, per column family ---- */
typedef struct { DB* db; int* idx; int n; int pos; unsigned id; } ITER;
static int kv_cmp(DB* db,int i,int j){
    KV* x=&db->kv[i]; KV* y=&db->kv[j];
    unsigned xl=x->kl-2, yl=y->kl-2;
    unsigned m=xl<yl?xl:yl;
    int c=memcmp(x->k+2,y->k+2,m);
    if(c) return c;
    return (int)xl-(int)yl;
}
static void msort_idx(DB* db,int* a,int* tmp,int lo,int hi){
    if(hi-lo<=1) return;
    int mid=(lo+hi)/2;
    msort_idx(db,a,tmp,lo,mid);
    msort_idx(db,a,tmp,mid,hi);
    int i=lo,j=mid,k=lo;
    while(i<mid && j<hi){
        if(kv_cmp(db,a[i],a[j])<=0) tmp[k++]=a[i++]; else tmp[k++]=a[j++];
    }
    while(i<mid) tmp[k++]=a[i++];
    while(j<hi) tmp[k++]=a[j++];
    for(int t=lo;t<hi;t++) a[t]=tmp[t];
}
static int keycmpi(DB* db,int i,const unsigned char*k,unsigned kl){
    KV* e=&db->kv[i];
    unsigned el=e->kl-2;
    unsigned m=el<kl?el:kl;
    int c=memcmp(e->k+2,k,m);
    if(c) return c;
    return (int)el-(int)kl;
}
static ITER* mkit(DB* db,unsigned id){
    ITER* t=(ITER*)malloc(sizeof(ITER));
    t->db=db; t->pos=0; t->id=id; t->n=0; t->idx=NULL;
    if(db==NULL) return t;
    pthread_mutex_lock(&db->mu);
    int cap=16,n=0; int* arr=(int*)malloc(sizeof(int)*cap);
    for(int i=0;i<db->n;i++){
        if(db->kv[i].kl<2) continue;
        if(db->kv[i].k[0]!=(id&0xff)||db->kv[i].k[1]!=((id>>8)&0xff)) continue;
        if(n>=cap){cap*=2; arr=(int*)realloc(arr,sizeof(int)*cap);}
        arr[n++]=i;
    }
    if(n>1){ int* tmp=(int*)malloc(sizeof(int)*n); msort_idx(db,arr,tmp,0,n); free(tmp); }
    pthread_mutex_unlock(&db->mu);
    t->n=n; t->idx=arr;
    return t;
}
void* rocksdb_create_iterator_cf(void* db,void* o,void* cf){ (void)o; return mkit((DB*)db,cfid(cf)); }
void* rocksdb_create_iterator(void* db,void* o){ (void)o; return mkit((DB*)db,0); }
unsigned char rocksdb_iter_valid(void* it){ ITER*t=(ITER*)it; return (t&&t->pos>=0&&t->pos<t->n)?1:0; }
void rocksdb_iter_seek_to_first(void* it){ ITER*t=(ITER*)it; if(t)t->pos=0; }
void rocksdb_iter_seek_to_last(void* it){ ITER*t=(ITER*)it; if(t)t->pos=t->n-1; }
void rocksdb_iter_seek(void* it,const char*k,unsigned kl){
    ITER*t=(ITER*)it; if(!t||!t->db)return;
    int lo=0,hi=t->n;
    while(lo<hi){int mid=(lo+hi)/2; if(keycmpi(t->db,t->idx[mid],(const unsigned char*)k,kl)<0) lo=mid+1; else hi=mid;}
    t->pos=lo;
}
void rocksdb_iter_seek_for_prev(void* it,const char*k,unsigned kl){
    ITER*t=(ITER*)it; if(!t||!t->db)return;
    int lo=0,hi=t->n;
    while(lo<hi){int mid=(lo+hi)/2; if(keycmpi(t->db,t->idx[mid],(const unsigned char*)k,kl)<=0) lo=mid+1; else hi=mid;}
    t->pos=lo-1;
}
void rocksdb_iter_next(void* it){ ITER*t=(ITER*)it; if(t)t->pos++; }
void rocksdb_iter_prev(void* it){ ITER*t=(ITER*)it; if(t)t->pos--; }
unsigned char* rocksdb_iter_key(void* it,unsigned* l){
    ITER*t=(ITER*)it;
    if(!t||!t->db||t->pos<0||t->pos>=t->n){ if(l)*l=0; return 0; }
    KV*e=&t->db->kv[t->idx[t->pos]];
    if(l)*l=e->kl-2;
    return e->k+2;
}
unsigned char* rocksdb_iter_value(void* it,unsigned* l){
    ITER*t=(ITER*)it;
    if(!t||!t->db||t->pos<0||t->pos>=t->n){ if(l)*l=0; return 0; }
    KV*e=&t->db->kv[t->idx[t->pos]];
    if(l)*l=e->vl;
    return e->v;
}
void rocksdb_iter_get_error(void* it,void* err){(void)it; if(err)*(void**)err=0;}
void rocksdb_iter_destroy(void* it){ ITER*t=(ITER*)it; if(t){free(t->idx); free(t);} }
void rocksdb_flush(void* db,void* o,void* err){
    (void)o; if(err)*(void**)err=0;
    DB* d=(DB*)db; if(!d) return;
    pthread_mutex_lock(&d->mu);
    save_locked(d);
    pthread_mutex_unlock(&d->mu);
}
void rocksdb_flush_cf(void* db,void* o,void* cf,void* err){(void)cf; rocksdb_flush(db,o,err);}
void rocksdb_close(void* db){
    DB* d=(DB*)db; if(!d) return;
    pthread_mutex_lock(&d->mu);
    save_locked(d);
    pthread_mutex_unlock(&d->mu);
}
void rocksdb_free(void* p){ free(p); }
unsigned long rocksdb_get_latest_sequence_number(void* db){(void)db; return 0;}
int rocksdb_property_int(void* db,const char*n,unsigned long*v){(void)db;(void)n; if(v)*v=0; return 0;}
unsigned char* rocksdb_property_value(void* db,const char*n){(void)db;(void)n; return 0;}
int rocksdb_property_int_cf(void* db,void*cf,const char*n,unsigned long*v){(void)db;(void)cf;(void)n; if(v)*v=0; return 0;}
unsigned char* rocksdb_property_value_cf(void* db,void*cf,const char*n){(void)db;(void)cf;(void)n; return 0;}
void rocksdb_approximate_sizes(void*db,int c,void*s,void*sl,void*e,void*el,void*sz,void*err){(void)db;(void)c;(void)s;(void)sl;(void)e;(void)el;(void)sz; if(err)*(void**)err=0;}
void rocksdb_approximate_sizes_cf(void*db,void*cf,int c,void*s,void*sl,void*e,void*el,void*sz,void*err){(void)db;(void)cf;(void)c;(void)s;(void)sl;(void)e;(void)el;(void)sz; if(err)*(void**)err=0;}

/* ---- generic stubs for unused rocksdb symbols ---- */
void* rocksdb_options_create(){ return (void*)1; }
void rocksdb_options_destroy(){}
void rocksdb_options_set_create_if_missing(){}
void rocksdb_options_set_paranoid_checks(){}
void rocksdb_options_set_write_buffer_size(){}
void rocksdb_options_set_db_write_buffer_size(){}
void rocksdb_options_set_max_open_files(){}
void rocksdb_options_set_max_write_buffer_number(){}
void rocksdb_options_set_min_write_buffer_number_to_merge(){}
void rocksdb_options_set_max_background_jobs(){}
void rocksdb_options_set_max_total_wal_size(){}
void rocksdb_options_set_keep_log_file_num(){}
void rocksdb_options_set_use_fsync(){}
void rocksdb_options_set_allow_mmap_reads(){}
void rocksdb_options_set_bytes_per_sync(){}
void rocksdb_options_set_compression(){}
void* rocksdb_block_based_options_create(){ return (void*)1; }
void rocksdb_block_based_options_destroy(){}
void rocksdb_block_based_options_set_no_block_cache(){}
void rocksdb_block_based_options_set_block_cache(){}
void rocksdb_block_based_options_set_filter_policy(){}
void* rocksdb_filterpolicy_create_bloom(){ return (void*)1; }
void rocksdb_block_based_options_set_cache_index_and_filter_blocks(){}
void rocksdb_block_based_options_set_cache_index_and_filter_blocks_with_high_priority(){}
void rocksdb_block_based_options_set_pin_l0_filter_and_index_blocks_in_cache(){}
void rocksdb_block_based_options_set_pin_top_level_index_and_filter(){}
void rocksdb_options_set_block_based_table_factory(){}
void* rocksdb_cache_create_lru(){ return (void*)1; }
void rocksdb_cache_destroy(){}
void* rocksdb_open(){ return (void*)1; }
void* rocksdb_list_column_families(){ return 0; }
void rocksdb_list_column_families_destroy(){}
void* rocksdb_optimistictransactiondb_open(){ return (void*)1; }
void* rocksdb_optimistictransactiondb_get_base_db(){ return 0; }
void rocksdb_optimistictransactiondb_close_base_db(){}
void rocksdb_optimistictransactiondb_close(){}
void* rocksdb_readoptions_create(){ return (void*)1; }
void rocksdb_readoptions_destroy(){}
void rocksdb_readoptions_set_iterate_upper_bound(){}
void rocksdb_readoptions_set_prefix_same_as_start(){}
void rocksdb_readoptions_set_total_order_seek(){}
void rocksdb_readoptions_set_snapshot(){}
void rocksdb_readoptions_set_verify_checksums(){}
void rocksdb_readoptions_set_fill_cache(){}
void* rocksdb_writeoptions_create(){ return (void*)1; }
void rocksdb_writeoptions_destroy(){}
void rocksdb_writeoptions_set_sync(){}
void* rocksdb_transaction_options_create(){ return (void*)1; }
void rocksdb_transaction_options_destroy(){}
void rocksdb_transaction_options_set_set_snapshot(){}
void* rocksdb_optimistictransaction_options_create(){ return (void*)1; }
void rocksdb_optimistictransaction_options_destroy(){}
void rocksdb_optimistictransaction_options_set_set_snapshot(){}
void* rocksdb_optimistictransaction_begin(){ return (void*)1; }
void rocksdb_transaction_destroy(){}
long llrocksdb_compiled_major(){ return 0; }
long llrocksdb_compiled_minor(){ return 0; }
void rocksdb_transaction_commit(){}
void rocksdb_transaction_rollback(){}
void* rocksdb_transaction_get(){ return 0; }
void* rocksdb_transaction_get_cf(){ return 0; }
void rocksdb_transaction_multi_get(){}
void rocksdb_transaction_put(){}
void rocksdb_transaction_put_cf(){}
void rocksdb_transaction_delete_cf(){}
void rocksdb_transaction_delete(){}
void* rocksdb_create_snapshot(){ return (void*)1; }
void rocksdb_release_snapshot(){}
long llrocksdb_snapshot_get_sequence_number(){ return 0; }
void rocksdb_multi_get(){}
void* rocksdb_flushoptions_create(){ return (void*)1; }
void rocksdb_flushoptions_destroy(){}
void rocksdb_flushoptions_set_wait(){}
void rocksdb_compact_range(){}
void rocksdb_compact_range_cf(){}
