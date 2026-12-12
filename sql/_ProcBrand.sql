SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _ProcBrand
   Düzeltilen SQL injection noktaları:
     @DBName       : "Use ' + @DBName + '" ile HAM ekleniyordu; boşluklu bir değerle araya komut sokulabiliyordu.
                     Artık köşeli parantez/boşluk temizlenip QUOTENAME ile ekleniyor (@DBNameQ).
     @LanguageCode : 3 yerde tırnak kaçışı olmadan '...' içine ekleniyordu (VARCHAR(3) olduğu için alan dar
                     ama tırnak ile sorgu bozulabiliyordu). Artık tek tırnaklar kaçışlanıyor (@LanguageCodeS).
   @PlatformID tinyint olduğu için CAST ile eklenmesi güvenli.
   Dönen kolonlar ve sonuç kümesi değiştirilmedi; normal değerlerde üretilen SQL aynı (sadece DB adı [..] içinde).
   ================================================================================================== */
/* Bu prosedürde TranType yok. Görevi: aktif ve silinmemiş markaları, seçilen dildeki adı, SEO bilgileri,
   ürün tipi ve SEO URL'si (Brand.Url boşsa UrlRewrite'tan) ile listeler; platforma göre filtreler.
   Sonuç SortNo, Name sırasında döner. */
ALTER PROC [dbo].[_ProcBrand]
@DBName				SYSNAME,
@DefaultLanguageCode	VARCHAR(3), /* GEREKSİZ: prosedürde hiç kullanılmıyor; uygulama gönderdiği için bırakıldı. */
@LanguageCode			VARCHAR(3)='TR',
@PlatformID				tinyint=0
AS
BEGIN
	/* [SQLi] Güvenli DB adı ve tırnakları kaçışlanmış dil kodu */
	DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
	IF @DBNameBare LIKE N'[[]%]' SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare,2,LEN(@DBNameBare)-2),N']]',N']')
	DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
	DECLARE @LanguageCodeS VARCHAR(10) = REPLACE(@LanguageCode,'''','''''')

	/* NOT: @PlatformID NVARCHAR(2)'ye çevriliyor; 100 ve üzeri değerlerde (tinyint 255'e kadar) dönüşüm hatası
	   alınır. Davranış korunmak için değiştirilmedi; ihtiyaç olursa NVARCHAR(3) yapılmalı. */
	DECLARE @SQL NVARCHAR(MAX)
	SET @SQL = 'Use ' +  @DBNameQ + 
	'
	SELECT        BrandLanguage.Description,BrandLanguage.SETitle,BrandLanguage.SEDescription,BrandLanguage.SEKeyword ,Brand.BrandID,  BrandLanguage.BrandName as Name,Brand.Description,  Brand.Logo,
                         Brand.SortNo,  iif(isnull(Brand.Url,'''')='''', UrlRewriteLanguage.FriendlyUrl,Brand.Url) as Url,ProductTypeLanguage.ProductTypeID,ProductTypeLanguage.ProductTypeName,Brand.PlatformID
FROM            UrlRewriteLanguage 
INNER JOIN      UrlRewrite ON UrlRewriteLanguage.UrlRewriteID = UrlRewrite.UrlRewriteID AND UrlRewrite.CmsPageID = 15 
INNER JOIN      Brand ON UrlRewrite.ParameterID = Brand.BrandID 
INNER JOIN      BrandLanguage ON Brand.BrandID = BrandLanguage.BrandID and BrandLanguage.LanguageCode=''' + @LanguageCodeS + '''
LEFT JOIN      ProductTypeLanguage ON Brand.ProductTypeID = ProductTypeLanguage.ProductTypeID and ProductTypeLanguage.LanguageCode=''' + @LanguageCodeS + '''
WHERE        (Brand.Active = 1) AND (Brand.Deleted = 0) and UrlRewriteLanguage.LanguageCode=''' + @LanguageCodeS + '''
and	(isnull(Brand.PlatformID,0)=0 or ( Brand.PlatformID & ' + CAST( @PlatformID AS NVARCHAR (2))  +' = Brand.PlatformID) )
ORDER BY Brand.SortNo,Brand.Name'
	EXEC SP_EXECUTESQL @SQL
END
GO
