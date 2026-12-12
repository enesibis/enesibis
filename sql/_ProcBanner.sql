SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
ALTER PROC [dbo].[_ProcBanner]
@DBName					SYSNAME,
@Trantype				INT,
@BannerID				INT,
@LanguageCode			VARCHAR(3),
@ContentID				INT=0,
@ParrentID				INT=0, /* Eğer parent ID geleckse ona bağlı tüm içerikler gelmesi */
@CategoryID				INT=NULL,
@BannerPosition				NVARCHAR(20)='Top',
@ParameterAdmin bigint=NULL, 
@PlatformID				INT=0

AS

/* ==================================================================================================
   GÜVENLİK İNCELEMESİ (2. tur) - _ProcBanner
   Önceki [SQLi] düzenlemesi yeterli; yeni SQL injection açığı bulunamadı:
     @DBName                       : beyaz liste (harf/rakam/_) + DB_ID kontrolü + QUOTENAME.
     @LanguageCode, @BannerPosition,
     @CategoryID, @PlatformID       : sp_executesql parametresi.
     @ParameterAdmin               : sadece IF içinde bit kontrolünde kullanılıyor, SQL metnine girmiyor.
   Bu turda kod değiştirilmedi; sadece çift tire yorumlar blok yoruma çevrildi ve notlar eklendi.
   GEREKSİZ: @BannerID, @ContentID, @ParrentID parametreleri hiçbir TranType'ta kullanılmıyor
             (uygulama gönderdiği için imzadan çıkarılmadı).
   ================================================================================================== */

/* =====================================================================================
   [SQLi] GİRDİ DOĞRULAMA
   - @DBName: harf/rakam/alt çizgi + sunucuda mevcut olmalı; "USE [..]" yerine QUOTENAME kullanılır
     (eski kodda adın içindeki "]" karakteri köşeli parantezden kaçmaya izin veriyordu).
   - @LanguageCode, @BannerPosition ve Member sorgusundaki DB adı artık SQL metnine eklenmez;
     sp_executesql parametresi olarak gider.
   ===================================================================================== */
IF @DBName IS NULL OR @DBName = N''
   OR @DBName COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
   OR DB_ID(@DBName) IS NULL
BEGIN
	RAISERROR(N'Invalid parameter: DBName', 16, 1);
	RETURN;
END

DECLARE @SQL NVARCHAR(MAX)
SELECT @SQL = N'USE ' + QUOTENAME(@DBName) + N'; '

DECLARE @ParamDef NVARCHAR(500) = N'@p_DBName SYSNAME, @p_LanguageCode VARCHAR(3), @p_BannerPosition NVARCHAR(20), @p_CategoryID INT, @p_PlatformID INT'


/* TranType 77 : Aktif tüm banner görsellerini (pozisyonu tanımlı bannerlar) sıralı olarak listeler.
   Dil, platform, kategori filtresi YOK; tüm diller ve platformlar birlikte döner. */
IF @Trantype=77
BEGIN
	/* Not: eski kodda CategoryID dolu/boş iki dal birebir aynı sorguyu üretiyordu; tek sorguya indirildi. */
	SELECT @SQL += N' select Name,ImageUrl,AlternateText, HeaderText,BannerImage.Url,BannerImage.ProductID, iif(OpenInNewTab=''1'', ''_blank'', ''_self'') AS OpenInNewTab,BannerImage.PlatformID,CategoryID,BannerPosition,LanguageCode,Banner.SliderType,Banner.Resize  from BannerImage 
	inner join Banner on BannerImage.BannerID= Banner.ID where Banner.BannerPosition is not null AND BannerImage.Active=1 and Banner.Active=1
	ORDER BY BannerImage.SortNo ASC'

	EXEC sp_executesql @SQL
	/* GEREKSİZ: eski hata ayıklama satırı: Select @SQL */
	return
END

/* TranType 777 : Vitrin için 2 sonuç kümesi döner:
   1) Banner görselleri (link tipine göre ürün/içerik/kategori/marka URL'si üretilir) + ana kategoriler
      ("Category" pozisyonu) + logosu olan markalar ("Brand" pozisyonu) birleşik liste.
      @ParameterAdmin'in 57. biti açıksa görsellerin bölgeye göre firma listesi (",1,5,") de gelir.
   2) Aktif bannerların ayarları (boyut, slider tipi, pozisyon, dil).
   NOT (mantık): @BannerPosition filtresi 1. kümede SADECE son UNION parçasına (markalar) uygulanıyor;
        banner görselleri ve kategoriler pozisyondan bağımsız hep döner. Bilinçli değilse ileride düzeltilmeli.
   NOT: @DealerSystemWebAddress hesaplanıyor ama sorguda kullanılmıyor (GEREKSİZ); ana yönetim DB adı
        "_TestShopproMainAdmin" sabit yazılmış, canlıda farklıysa hata verir. */
IF @Trantype=777
BEGIN
	SELECT @SQL += N' 
	DECLARE @DealerSystemWebAddress NVARCHAR(250);
	select top 1 @DealerSystemWebAddress=DealerSystemWebAddress from _TestShopproMainAdmin.dbo.member where Member.DBName=@p_DBName and isnull(Member.ParameterMember,0)=32

	select distinct
	isnull(BannerLanguage.BannerName,Banner.Name) as Name, isnull(BannerLanguage.BannerText,banner.Text) as Text,''/Images/Banner/Big/''+BannerImage.ImageUrl as ImageUrl,AlternateText, HeaderText, ShowOnlyCompaigners,   isnull(cast(Companies.CompanyID as nvarchar(max)), cast(BannerImage.CompanyID AS nvarchar(max))) AS CompanyID,'

	SELECT @SQL += N' 0 as UsePopup , '

	SELECT @SQL += N' CASE 
		WHEN BannerImage.linktype = 1 THEN productlanguage.FriendlyName + ''-p-'' + BannerImage.parameterId
		WHEN BannerImage.linktype = 2 THEN UrlRewriteLanguage.FriendlyUrl
		WHEN BannerImage.linktype = 3 THEN CategoryLanguage.FriendlyName + ''-c-'' + BannerImage.parameterId
		WHEN BannerImage.linktype = 4 THEN BrandLanguage.FriendlyName + ''-b-'' + BannerImage.parameterId
		ELSE BannerImage.Url
	END AS Url,
	BannerImage.ProductID, iif(OpenInNewTab=''1'', ''_blank'', ''_self'') AS OpenInNewTab,BannerImage.PlatformID,Banner.CategoryID as ID,BannerPosition,BannerImage.LanguageCode,Banner.SliderType,Banner.Resize,Banner.Width, BannerImage.SortNo  
	from BannerImage 
	inner join Banner on BannerImage.BannerID= Banner.ID
	left join BannerLanguage on BannerLanguage.BannerID = Banner.ID and BannerLanguage.LanguageCode=@p_LanguageCode
	LEFT JOIN productlanguage 
		ON BannerImage.parameterId = productlanguage.ProductID 
		AND productlanguage.languagecode = @p_LanguageCode
	LEFT JOIN CmsContent 
		ON BannerImage.parameterId = CmsContent.ID
	LEFT JOIN CmsContentLanguage 
		ON CmsContent.ID = CmsContentLanguage.CmsContentID 
		AND CmsContentLanguage.LanguageCode = @p_LanguageCode
	LEFT JOIN UrlRewrite 
		ON CmsContent.ID = UrlRewrite.ParameterID
	LEFT JOIN UrlRewriteLanguage 
		ON UrlRewrite.UrlRewriteID = UrlRewriteLanguage.UrlRewriteID 
		AND UrlRewriteLanguage.LanguageCode = @p_LanguageCode
	LEFT JOIN CategoryLanguage 
		ON BannerImage.parameterId = CategoryLanguage.CategoryID 
		AND CategoryLanguage.languagecode = @p_LanguageCode
	LEFT JOIN BrandLanguage 
		ON BannerImage.parameterId = BrandLanguage.BrandID 
		AND BrandLanguage.languagecode = @p_LanguageCode '

	if @ParameterAdmin&power(CONVERT(bigint,2),57)=power(CONVERT(bigint,2),57) 
		SELECT @SQL += N' left join ( SELECT t.RegionID,
		'',''+STUFF(ISNULL((SELECT '','' + cast(CompanyID as nvarchar)
				FROM Company
				WHERE Company.RegionID = t.RegionID and isnull(RegionID,0)<>0
				GROUP BY CompanyID
			FOR XML PATH (''''), TYPE).value(''.'',''VARCHAR(max)''), ''''), 1, 1, '''')+'','' CompanyID
		FROM Company t
		GROUP BY t.RegionID) as Companies on Companies.RegionID=BannerImage.RegionID '
	else
		SELECT @SQL += N'  left join company Companies on Companies.CompanyID=-3 '

	SELECT @SQL += N' where Banner.BannerPosition is not null and BannerImage.Active=1 and Banner.Active=1

	union all
	select CategoryLanguage.Name,banner.Text,iif(Category.CategoryImage='''',NULL,''/Images/Category/''+Category.CategoryImage) as ImageUrl,CategoryLanguage.Name as AlternateText,'''' as HeaderText,0 as ShowOnlyCompaigners,NULL as  CompanyID,0 as UsePopup ,''/''+cast(CategoryLanguage.FriendlyName +''-c-''+  cast(Category.CategoryID as nvarchar(500))   as nvarchar(500)) as Url,NULL as ProductID,''_self'' as OpenInNewTab,Category.PlatformID,Category.CategoryID as ID,''Category'' as BannerPosition,CategoryLanguage.LanguageCode,NULL as SliderType,NULL as Resize,NULL as Width, isnull(BannerImage.SortNo,100) as SortNo
	from Category
	inner join CategoryLanguage on Category.CategoryID=CategoryLanguage.CategoryID
	inner join banner on banner.BannerPosition=''Category''
	left join bannerImage on banner.ID=BannerImage.BannerID and 1=2
	where Category.Active = ''1'' and ISNULL(Category.ParrentID,0) = 0

	union all
	select BrandLanguage.BrandName as Name,banner.Text,iif(Brand.Logo='''',NULL,''/Images/Brand/''+Brand.Logo) as ImageUrl,BrandLanguage.BrandName as AlternateText,'''' as HeaderText,0 as ShowOnlyCompaigners,NULL as  CompanyID,0 as UsePopup ,''/''+cast(BrandLanguage.FriendlyName +''-b-''+  cast(Brand.BrandID as nvarchar(500))   as nvarchar(500)) as Url,NULL as ProductID,''_self'' as OpenInNewTab,Brand.PlatformID,Brand.BrandID as ID,''Brand'' as BannerPosition,BrandLanguage.LanguageCode,NULL as SliderType,NULL as Resize,NULL as Width, BannerImage.SortNo from Brand
	inner join BrandLanguage on Brand.BrandID=BrandLanguage.BrandID
	inner join banner on banner.BannerPosition=''Brand''
	left join bannerImage on banner.ID=BannerImage.BannerID
	where Brand.Active = ''1'' and BrandLanguage.LanguageCode=@p_LanguageCode '

	SELECT @SQL += N' and Brand.Logo is not null'

	if not @BannerPosition is null
		SELECT @SQL += N'  and Banner.BannerPosition=@p_BannerPosition '

	SELECT @SQL += N' 
	order by bannerImage.sortno
	'

	SELECT @SQL += N'select isnull(bannerLanguage.LanguageCode,''TR'') as LanguageCode, SortNo,isnull(BannerLanguage.BannerText,banner.Text) as Text, isnull(BannerLanguage.BannerName,Name) as Name,Width,Height,kWidth,kHeight,SliderType,Resize,BannerPosition,PlatformID,ShowTitle,BannerScreen,PopupWidth from banner
	left join BannerLanguage on BannerLanguage.BannerID = Banner.ID
	where banner.active = 1 
	'

	if not @BannerPosition is null
		SELECT @SQL += N' and  Banner.BannerPosition=@p_BannerPosition '

	EXEC sp_executesql @SQL, @ParamDef
		,@p_DBName = @DBName
		,@p_LanguageCode = @LanguageCode
		,@p_BannerPosition = @BannerPosition
		,@p_CategoryID = @CategoryID
		,@p_PlatformID = @PlatformID
	/* GEREKSİZ: eski hata ayıklama satırı: Select @SQL */
	return
END 

/* TranType 8 : Verilen pozisyondaki (@BannerPosition) aktif banner görsellerini listeler. Kategoriye bağlı
   bannerlarda sadece @CategoryID'ye ait olanlar, kategorisiz bannerlar her zaman gelir.
   NOT (mantık): Platform filtresi (@PlatformID) sadece @LanguageCode dolu iken uygulanıyor;
        @LanguageCode boş/NULL ise tüm diller VE tüm platformlar döner.
   NOT: @BannerPosition NULL verilirse hiç satır dönmez. */
if @Trantype=8
BEGIN
	/* Eski kodda NULL @CategoryID tüm SQL metnini NULL yapıyor ve hiçbir şey dönmüyordu; aynı davranış korunur. */
	IF @CategoryID IS NULL
		RETURN

	SELECT @SQL += N' select ImageUrl,AlternateText, HeaderText,CategoryID, BannerImage.Url,BannerImage.ProductID, iif(OpenInNewTab=''1'', ''_blank'', ''_self'') AS OpenInNewTab,BannerImage.PlatformID from BannerImage 
	inner join Banner on BannerImage.BannerID= Banner.ID
	where Banner.BannerPosition=@p_BannerPosition AND BannerImage.Active=1 and Banner.Active=1
	 and isnull( Banner.CategoryID,0) = CASE
			  WHEN isnull(Banner.CategoryID,0) <> 0 THEN @p_CategoryID
			  ELSE 0
		   END
	'

	IF(@LanguageCode<>'')
		SELECT @SQL += N' AND LanguageCode=@p_LanguageCode
	and	(isnull(Banner.PlatformID,0)=0 or ( Banner.PlatformID & @p_PlatformID = Banner.PlatformID))
	'

	SELECT @SQL += N' ORDER BY BannerImage.SortNo ASC'

	EXEC sp_executesql @SQL, @ParamDef
		,@p_DBName = @DBName
		,@p_LanguageCode = @LanguageCode
		,@p_BannerPosition = @BannerPosition
		,@p_CategoryID = @CategoryID
		,@p_PlatformID = @PlatformID
	/* GEREKSİZ: eski hata ayıklama satırı: Select @SQL */
	return
END
GO
