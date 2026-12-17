/* Reuse exactly the same pinned source and Linux shims as the merged directory harness. */
#define main overlay_fixture_main
#include "harness.c"
#undef main
#include <openssl/evp.h>

int main(int argc,char **argv) {
    check(argc==3,"expected image and inventory");
    romfs_img *image=romfs_image_open(argv[1]);
    check(image!=NULL && !image->damaged,"invalid image or damaged entries");
    FILE *fh=fopen(argv[2],"rb");
    check(fh!=NULL,"missing entry list");
    char *line=NULL;
    size_t capacity=0;
    uint64_t count=0,bytes=0,regular=0;
    uint8_t *seen=calloc(image->n,1),*buffer=malloc(1024*1024);
    EVP_MD_CTX *ctx=EVP_MD_CTX_new();
    check(ctx && buffer && seen,"allocation");
    for(uint64_t i=0;i<image->n;i++)regular+=(image->e[i].type!=0);
    for(ssize_t length;(length=getline(&line,&capacity,fh))>=0;){
        check(length>68 && line[64]=='\t' && line[length-1]=='\n',"invalid index row");
        line[length-1]=0;
        char *sep;
        unsigned long long size=strtoull(line+65,&sep,10);
        check(*sep=='\t' && sep[1]=='/',"invalid size/path");
        const char *path=sep+1;
        int64_t idx=img_find(image,path);
        if(idx<0 || !image->e[idx].type || seen[idx] || image->e[idx].b!=size)
            die("Missing or duplicate file, or size mismatch: %s\n",path);
        seen[idx]=1;
        check(EVP_DigestInit_ex(ctx,EVP_sha256(),NULL)==1,"SHA256 init");
        for(uint64_t pos=0;pos<size;){
            size_t amount=size-pos>1048576?1048576:size-pos;
            check(romfs_image_read(image->fd,buffer,amount,(off_t)(image->e[idx].a+pos)),"file bytes");
            check(EVP_DigestUpdate(ctx,buffer,amount)==1,"SHA256 update");
            pos+=amount;
        }
        unsigned char hash[EVP_MAX_MD_SIZE];
        unsigned int used=0;
        check(EVP_DigestFinal_ex(ctx,hash,&used)==1 && used==32,"SHA256 final");
        char actual[65];
        for(unsigned i=0;i<used;i++)snprintf(actual+2*i,3,"%02x",hash[i]);
        if(memcmp(line,actual,64))die("SHA256 mismatch: %s\n",path);
        count++;bytes+=size;
    }
    check(feof(fh) && count==regular,"incomplete inventory");
    printf("%llu %llu\n",(unsigned long long)count,(unsigned long long)bytes);
    free(line);free(seen);free(buffer);EVP_MD_CTX_free(ctx);
    fclose(fh);
    romfs_image_close(image);
    return 0;
}
