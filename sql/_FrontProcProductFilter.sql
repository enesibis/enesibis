SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

/* ==================================================================================================
   GÜVENLİK İNCELEMESİ (ikinci tur) - _FrontProcProductFilter
   Bu sürümde önceki bir [SQLi] düzenlemesi zaten vardı (DBName, ID listeleri, LanguageCode, serbest metinler).
   Bu turda kapatılan açıklar:
     1) @SortExpression: karakter kontrolü harf ve boşluktan oluşan komutları engellemiyordu.
        'ProductID DELETE Customer', 'ProductID TRUNCATE TABLE Product', 'ProductID DROP TABLE X' gibi
        değerler ORDER BY'dan sonra yeni komut olarak çalışıyordu. Artık her öğe tek kolon (+ASC/DESC) olmalı.
     2) @FilterValue: kara listede olmayan yollarla hata/evet-hayır üzerinden veri sızdırma
        (JOIN Customer ... ON CONVERT(INT, Customer.Email)=1), WHILE ile sonsuz döngü, KILL/SET/BEGIN TRAN,
        tek @ ile değişken erişimi, DB..Tablo erişimi mümkündü. Kara liste genişletildi.
   KALAN RİSK: @FilterValue yapısı gereği ham SQL parçasıdır; kara liste %100 güvence vermez
        (örn. Price.PurchasePrice üzerinden evet/hayır çıkarımı, çok sayıda JOIN ile ağır sorgu). Kalıcı çözüm
        uygulamanın ham SQL yerine FilterValueID listesi göndermesidir.
   Dönen kolonlar ve sonuç kümeleri değiştirilmedi.
   NOT (gereksiz): kullanılmayan parametreler: @Purchasable, @DefaultLanguageCode, @PriceBy, @CampaignID, @DataTable,
        @New, @Sale, @ListVariations, @DiscountType, @ShowMultipleQuantity, @ShowProducts, @QuantityWaitingInOrder,
        @FilterCount, @ProductOfTheMonth, @ProductOfTheWeek, @ProductOfTheDay, @ProductOfTheDiscount, @ProductOfTheNew,
        @FromPlatform, @RunFlat, @Seal, @Zero, @SecondHAnd, @MostViewed, @MostSaled, @MainProductParameter,
        @MostRelevantOnly, @VariationKeyID, @ProductName, @degerler, @ShowStock, @UsePromotion, @UsePreviousNextImages,
        @Expiry, @GetFilter, @NewVariation, @ShowRelatedVehicle, @FilterID, @IsLogin, @DepotIDs, @UseCurrencyType,
        @CurrencyPriceType, @ParameterVariant, @ParameterDesign, @ProductCount, @CartLimit.
   NOT (gereksiz): @Counter ve @BlacklistCountTime_ tanımlanıyor ama kullanılmıyor; @LogStart ve @CustomerGroupIDs
        parametre değerleri içeride eziliyor.
   ================================================================================================== */
ALTER   PROCEDURE [dbo].[_FrontProcProductFilter] @DBName SYSNAME
	,@Trantype INT
	,@SortExpression NVARCHAR(250) = 'ProductID'
	,@RowStartIndex INT = 1
	,@RowEndIndex INT = 24
	,@ParameterOrder BIGINT = NULL
	,@Purchasable BIT = 1
	,@ConsumerPrice BIT = 0
	,@CategoryID INT = NULL
	,@LanguageCode VARCHAR(3) = 'TR'
	,@DefaultLanguageCode VARCHAR(3) = 'TR'
	,@CustomerID UNIQUEIDENTIFIER = NULL
	,@BrandID INT = NULL
	,@CurrencyID INT = NULL
	,@PriceBy NVARCHAR(250) = NULL
	,@BrandIDValues NVARCHAR(300) = NULL
	/* Filreleme için */
	,@VariationValueIDS NVARCHAR(300) = NULL
	/* Filreleme için */
	,@FilterValueIDS NVARCHAR(300) = NULL
	,@FilterKeyIDs INT = 0
	/* Filreleme için */
	,@MinPrice DECIMAL(18, 2) = - 1
	/* Filreleme için */
	,@MaxPrice DECIMAL(18, 2) = - 1
	/* Filreleme için */
	,@Stock INT = 0
	,@Top INT = 0
	,@CampaignID INT = 0
	,@Mainpage INT = 0
	,@DataTable INT = 0
	,@New INT = 0
	,@Sale INT = 0
	,@AllProducts INT = 1
	/* İlgili kategori ve alt kategorilerin tümünü getirir */
	,@UseFiltering INT = 7
	,@ListVariations INT = 0
	/* Tüm ürünlere ilk varyasyonları getirir */
	,@ProductID NVARCHAR(Max) = NULL
	,@DiscountType NVARCHAR(10) = 'P'
	,@ShowMultipleQuantity INT = 0
	,@PriceDecimal INT = 2
	,@TaxInRatio INT = 1
	,@ProductCode NVARCHAR(MAX) = NULL
	,@OEMCode NVARCHAR(MAX) = NULL
	,@ShowProducts INT = 1
	,@ProductSearchType NVARCHAR(MAX) = NULL /* @New @sale gibi parametreler tek alandan yapalım diye kurduk */
	,@ProductShortCode NVARCHAR(250) = NULL
	,@RelatedProductID INT = NULL
	,@SupplierName NVARCHAR(250) = NULL
	,@MinStockFilter INT = 0
	,@FilterExpiry NVARCHAR(20) = NULL
	,@FilterValue NVARCHAR(MAX) = NULL
	,@ListProductImages NVARCHAR(5) = 0
	,@ManufacturerPartNumber NVARCHAR(MAX) = NULL
	,@ProductReplaceSearchText NVARCHAR(250) = NULL
	,@VariationDesignType NVARCHAR(250) = '0'
	,@QuantityWaitingInOrder BIT = 0
	,@FilterCount INT = 0
	,@ParameterXml INT = 0
	,@ProductOfTheMonth BIT = 0
	,@ProductOfTheWeek BIT = 0
	,@ProductOfTheDay BIT = 0
	,@ProductOfTheDiscount BIT = 0
	,@ProductOfTheNew BIT = 0
	,@ProductShow INT = 0
	,@PlatformID TINYINT = 0
	,@VariationVisible TINYINT = 0
	,@CompareShow INT = 0
	,@GetFiltering INT = 1
	,@FromPlatform INT = 0
	,@CustomerIncreaseRate DECIMAL(18, 3) = 1
	,@CustomerGroupDiscount DECIMAL(18, 2) = 0
	,@NoTax BIT = 0
	,@CompanyID INT = 0
	,@CustomerGroupID INT = 0
	,@DiscountOption INT = 0
	,@FromJson BIT = 0
	/* lastik filtreleme parametreleri : ENES : 05.09.2018 */
	,@ProductType INT = NULL
	,@VehicleType INT = NULL
	,@WidthID INT = NULL
	,@HeightID INT = NULL
	,@DiaID INT = NULL
	,@Season NVARCHAR(100) = NULL
	,@RunFlat BIT = NULL
	,@Seal BIT = NULL
	,@Zero BIT = NULL
	,@SecondHAnd INT = NULL
	/* LastikIkinciEl = 1, LastikRunFlat = 2, LastikSeal = 4; */
	,@TireFilter INT = NULL
	,@ProductPropModelID INT = NULL
	,@ProductPropBrandID INT = NULL
	,@ProductPropYearID INT = NULL
	,@ProductPropMotorID INT = NULL
	,@MostViewed BIT = 0
	,@MostSaled BIT = 0
	,@ProductSQLType SMALLINT = 1
	,@RegionID SMALLINT = 0
	,@MainProducts SMALLINT = 0
	,@SeoTagID INT = 0
	,@ParameterStock INT = 0 /* müşteri temsicli depyu görsün görmesin */
	,@PromotionID INT = 0 /* promosyonlu ürünler sayfası için */
	,@UserAccountID NVARCHAR(100) = NULL
	,@MainProductParameter SMALLINT = 0
	,@CartTime INT = 0
	,@DepotID NVARCHAR(300) = NULL
	,@RelType TINYINT = 0
	,@MostRelevantOnly TINYINT = 0
	/*productdetail*/
	,@VariationKeyID INT = NULL
	,@ProductName NVARCHAR(250) = NULL /* gerek yok */
	,@degerler INT = NULL
	,@ShowStock INT = NULL
	,@UsePromotion INT = 0
	,@UsePreviousNextImages INT = 0
	,@Expiry INT = 0
	,@GetFilter INT = 0
	,@NewVariation INT = 0
	,@PreSales INT = 0
	,@ShowRelatedVehicle INT = 0
	,@FilterID INT = 0
	,@IPAddress NVARCHAR(200) = NULL
	,@LogStart BIT = 0
	,@IsLogin BIT = NULL
	,@CustomerGroupIDs NVARCHAR(200) = NULL
	,@DepotIDs NVARCHAR(MAX) = NULL
	,@UseCurrencyType NVARCHAR(5) = 'true'
	,@CurrencyPriceType NVARCHAR(5) = '1'
	/*ParamSQL Parametreleri*/
	,@ParameterVariant NVARCHAR(50) = NULL
	,@BlacklistCounter INT = NULL
	,@BlacklistCountTime DATETIME = NULL
	,@BlacklistDbName NVARCHAR(150) = NULL
	,@BlacklistIpAddress NVARCHAR(200) = NULL
	,@ParameterAdmin BIGINT = NULL
	,@ParameterDesign BIGINT = NULL
	,@DoNotShowPrice INT = NULL
	,@ParameterProductDetail2 BIGINT = NULL
	,@ProductCount INT = 0
	,
	/*Company*/
	@ParameterCompany INT = 0
	,@CartLimit DECIMAL(18, 2) = NULL
	,@CustomerDiscount1 DECIMAL(18, 2) = 0
	,@CustomerDiscount2 DECIMAL(18, 2) = 0
	,@CustomerDiscount3 DECIMAL(18, 2) = 0
	,@CustomerDiscountID INT = 0
	,@ParameterSoftware INT = 0
	,
	/*Customer*/
	@CustomerDiscount DECIMAL(18, 2) = 0
	,@CustomerExtraDiscount DECIMAL(18, 2) = 0
	,@ParameterCustomer INT = 0
	,@ParameterCustomerGroup INT = 0
	,
	/*iptal*/
	@CompanyCurrencyID INT = NULL
AS
SET NOCOUNT ON;

/* =====================================================================================
   [SQLi] GİRDİ DOĞRULAMA
   - @DBName: harf/rakam/alt çizgi + sunucuda mevcut olmalı; her yerde QUOTENAME ile eklenir.
   - ID listeleri (@ProductID, @DepotID, @BrandIDValues, @VariationValueIDS, @FilterValueIDS):
     yalnızca rakam, virgül ve boşluk.
   - @LanguageCode yalnızca harf; @VariationDesignType yalnızca sayı.
   - @SortExpression ORDER BY'a eklendiği için yalnızca kolon adı/virgül/boşluk/nokta (parantez, tırnak, ; yok).
   - @FilterValue doğrudan SQL parçası olarak ekleniyor (tasarım gereği). Tehlikeli karakter ve
     anahtar kelimeler reddedilir; kalıcı çözüm için uygulama tarafında ID listesine çevrilmeli.
   - Serbest metinler (@OEMCode, @ManufacturerPartNumber, @ProductCode, @ProductShortCode,
     @SupplierName, @Season, @ProductReplaceSearchText) ve DB'den gelen @PriceCode
     SQL metnine eklenmez; sp_executesql parametresi olarak gönderilir.
   Desen kontrolleri harf aralıkları collation'dan etkilenmesin diye BIN collation ile yapılır.
   ===================================================================================== */
DECLARE @SecErr NVARCHAR(200) = NULL

IF @DBName IS NULL OR @DBName = N''
   OR @DBName COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
   OR DB_ID(@DBName) IS NULL
	SET @SecErr = N'Invalid parameter: DBName'
ELSE IF @LanguageCode IS NOT NULL AND @LanguageCode COLLATE Latin1_General_BIN LIKE '%[^A-Za-z]%'
	SET @SecErr = N'Invalid parameter: LanguageCode'
ELSE IF @ProductID IS NOT NULL AND @ProductID COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	SET @SecErr = N'Invalid parameter: ProductID'
ELSE IF @DepotID IS NOT NULL AND @DepotID COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	SET @SecErr = N'Invalid parameter: DepotID'
ELSE IF @BrandIDValues IS NOT NULL AND @BrandIDValues COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	SET @SecErr = N'Invalid parameter: BrandIDValues'
ELSE IF @VariationValueIDS IS NOT NULL AND @VariationValueIDS COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	SET @SecErr = N'Invalid parameter: VariationValueIDS'
ELSE IF @FilterValueIDS IS NOT NULL AND @FilterValueIDS COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	SET @SecErr = N'Invalid parameter: FilterValueIDS'
ELSE IF @VariationDesignType IS NOT NULL AND (LTRIM(RTRIM(@VariationDesignType)) = N'' OR LTRIM(RTRIM(@VariationDesignType)) COLLATE Latin1_General_BIN LIKE N'%[^0-9-]%')
	SET @SecErr = N'Invalid parameter: VariationDesignType'
ELSE IF @SortExpression IS NOT NULL AND REPLACE(REPLACE(@SortExpression, N'[', N''), N']', N'') COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_, .]%'
	SET @SecErr = N'Invalid parameter: SortExpression'
/* GÜVENLİK (ek): Karakter kontrolü yalnız harf/boşluk içeren komutları engellemiyordu.
   Örn. @SortExpression = 'ProductID DELETE Customer' ya da 'ProductID TRUNCATE TABLE Product' kontrolden geçip
   "Order by ProductID DELETE Customer ;" olarak YENİ BİR KOMUT çalıştırıyordu.
   Artık virgülle ayrılan her öğe yalnızca tek kolon adı (+ isteğe bağlı ASC/DESC) olabilir. */
ELSE IF @SortExpression IS NOT NULL AND EXISTS (
	SELECT 1
	FROM STRING_SPLIT(REPLACE(REPLACE(@SortExpression, N'[', N''), N']', N''), N',') AS s
	CROSS APPLY (SELECT LTRIM(RTRIM(s.value)) COLLATE Latin1_General_CI_AS AS v) AS a
	CROSS APPLY (SELECT CASE WHEN a.v LIKE N'% asc' OR a.v LIKE N'% desc'
	                         THEN RTRIM(LEFT(a.v, LEN(a.v) - CHARINDEX(N' ', REVERSE(a.v))))
	                         ELSE a.v END AS c) AS b
	WHERE b.c LIKE N'% %')
	SET @SecErr = N'Invalid parameter: SortExpression'

/* @FilterValue: SQL parçası olduğu için kara liste kontrolü */
IF @SecErr IS NULL AND ISNULL(@FilterValue, N'') <> N''
BEGIN
	DECLARE @fv NVARCHAR(MAX) = N' ' + REPLACE(REPLACE(REPLACE(@FilterValue, NCHAR(9), N' '), NCHAR(10), N' '), NCHAR(13), N' ') + N' '

	IF @fv COLLATE Latin1_General_BIN LIKE N'%[^ -~]%'          /* yalnızca yazdırılabilir ASCII */
	   OR @fv LIKE N'%;%' OR @fv LIKE N'%-[-]%' OR @fv LIKE N'%/*%' OR @fv LIKE N'%*/%'
	   OR @fv LIKE N'%''%' OR @fv LIKE N'%"%' OR @fv LIKE N'%@@%'
	   /* GÜVENLİK (ek): dinamik SQL içindeki değişkenlere (@CountProductIDs, @p_...) erişim ve
	      başka veritabanına iki noktalı (DB..Tablo) erişim engellenir. */
	   OR @fv LIKE N'%@%' OR @fv LIKE N'%..%'
	   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]0x%'
	   OR EXISTS (
			SELECT 1
			FROM (VALUES (N'select'),(N'exec'),(N'execute'),(N'insert'),(N'update'),(N'delete'),(N'drop'),
			             (N'alter'),(N'create'),(N'truncate'),(N'merge'),(N'grant'),(N'revoke'),(N'deny'),
			             (N'shutdown'),(N'waitfor'),(N'declare'),(N'union'),(N'into'),(N'openrowset'),
			             (N'openquery'),(N'opendatasource'),(N'backup'),(N'restore'),(N'dbcc'),(N'char'),
			             (N'nchar'),(N'use'),
			             /* GÜVENLİK (ek): noktalı virgülsüz yeni komut başlatabilen kelimeler (WHILE 1=1 ile sonsuz döngü,
			                KILL, SET, BEGIN TRAN vb.) */
			             (N'kill'),(N'while'),(N'begin'),(N'set'),(N'print'),(N'raiserror'),(N'throw'),(N'reconfigure'),
			             (N'checkpoint'),(N'goto'),(N'return'),(N'commit'),(N'rollback'),(N'save'),(N'bulk'),(N'if'),
			             (N'readtext'),(N'writetext'),(N'updatetext'),(N'setuser'),(N'revert'),(N'openjson'),(N'openxml'),
			             /* GÜVENLİK (ek): sistem katalogları ve hassas tablolar. Bunlar JOIN parçasına eklenip
			                ' ON CONVERT(INT, Customer.Email) = 1' gibi hata mesajı ya da evet/hayır sonucu ile veri sızdırılabiliyordu. */
			             (N'information_schema'),(N'master'),(N'msdb'),(N'tempdb'),(N'user'),(N'password'),
			             (N'customer'),(N'customeraddress'),(N'company'),(N'useraccount'),(N'settings'),(N'dealersettings'),
			             (N'order'),(N'orderdetail'),(N'invoiceorder'),(N'invoiceorderdetail'),(N'parameter'),
			             (N'db_name'),(N'host_name'),(N'app_name'),(N'original_login'),(N'session_user'),
			             (N'system_user'),(N'current_user'),(N'serverproperty'),(N'databasepropertyex')) AS k(w)
			WHERE @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]' + k.w + N'[^A-Za-z0-9_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]xp[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]sp[_]%'
			   /* GÜVENLİK (ek): sistem nesneleri/fonksiyonları (sys.*, sysobjects, fn_*, suser_*, user_*, object_*, col_*,
			      schema_*, is_*, has_*) */
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]sys%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]fn[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]suser%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]user[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]object[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]col[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]schema[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]is[_]%'
			   OR @fv COLLATE Latin1_General_CI_AS LIKE N'%[^A-Za-z0-9_]has[_]%'
		)
		SET @SecErr = N'Invalid parameter: FilterValue'
END

IF @SecErr IS NOT NULL
BEGIN
	RAISERROR(@SecErr, 16, 1);
	RETURN;
END

DECLARE @QDB NVARCHAR(260) = QUOTENAME(@DBName)

/* Dinamik SQL'e parametre olarak gidecek serbest metinler (eski kodla aynı uzunluk sınırları korunur: */
/* CAST(x AS NVARCHAR) = 30 karakter) */
DECLARE @pv_SupplierName NVARCHAR(30) = CAST(@SupplierName AS NVARCHAR(30))
	,@pv_Season NVARCHAR(30) = CAST(@Season AS NVARCHAR(30))
	,@pv_OEMCode NVARCHAR(30) = CAST(@OEMCode AS NVARCHAR(30))
	,@pv_ManufacturerPartNumber NVARCHAR(30) = CAST(@ManufacturerPartNumber AS NVARCHAR(30))
	,@pv_ProductCode NVARCHAR(30) = CAST(@ProductCode AS NVARCHAR(30))
	,@pv_ProductShortCode NVARCHAR(250) = @ProductShortCode

DECLARE @ExecParamDef NVARCHAR(MAX) = N'@p_PriceCode NVARCHAR(200), @p_SupplierName NVARCHAR(30), @p_Season NVARCHAR(30),
	@p_OEMCode NVARCHAR(30), @p_ManufacturerPartNumber NVARCHAR(30), @p_ProductCode NVARCHAR(30), @p_ProductShortCode NVARCHAR(250)'
DECLARE @SQLExec NVARCHAR(MAX)
/* ========================== [SQLi] GİRDİ DOĞRULAMA SONU ========================== */


BEGIN
	/* NOT: CAST(... AS NVARCHAR(2)) nedeniyle 100 ve üzeri CurrencyID '*' olur ve dönüşüm hatası verir. Davranış korunmuştur. */
	SET @CurrencyID = CAST(ISNULL(@CurrencyID, 1) AS NVARCHAR(2))
	SET @ParameterSoftware = isnull(@ParameterSoftware, 0)

	IF @PlatformID = 1
		AND isnull(@CompanyID, 0) = 0
		RETURN

	DECLARE @SQLGERCEK VARCHAR(MAX)
	DECLARE @SQL1a NVARCHAR(MAX)
	DECLARE @SQL2a NVARCHAR(MAX)
	DECLARE @SQL3a NVARCHAR(MAX)
	DECLARE @SQL4a NVARCHAR(MAX)
	DECLARE @SQL4 NVARCHAR(MAX)
	DECLARE @SQL5 NVARCHAR(MAX)
	DECLARE @SQL6 NVARCHAR(MAX)
	DECLARE @SQL7 NVARCHAR(MAX)
	DECLARE @SQLTemp NVARCHAR(MAX)
	DECLARE @SQLDetail NVARCHAR(MAX) = ''
	DECLARE @SQLPromotion NVARCHAR(MAX) = ''
	DECLARE @DiscountOptionString NVARCHAR(600)
	DECLARE @DiscountOptionString13 NVARCHAR(600) /* Discount 13 için ayrı yaptım */
	DECLARE @ParamSqlSetting AS NVARCHAR(max)

	DECLARE @DiscChain NVARCHAR(MAX) = ' * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100)* ( 1- TblProva.Discount11/100)* ( 1- TblProva.Discount12/100)* ( 1- TblProva.Discount13/100)* ( 1- TblProva.Discount14/100) '

	SET @ParamSqlSetting = 'USE ' + @QDB + ';
		select @PriceDecimal=SettingValue from Settings  where SettingKey=''PriceDecimal'''

	DECLARE @priceDecimalValue INT

	EXEC sp_executesql @ParamSqlSetting
		,N'@PriceDecimal int OUTPUT'
		,@PriceDecimal = @priceDecimalValue OUTPUT

	SET @PriceDecimal = @priceDecimalValue

	/* TRANTYPE 2 - ARAMA EŞ ANLAMLILARI: ProductSearch tablosundaki arama metni / yerine geçen metin listesini döner
	   (@ProductReplaceSearchText doluysa sadece o metin). */
	IF @Trantype = 2 /* ProductSerach tablosudan */
	BEGIN
		/* [SQLi] Arama metni parametre olarak gider */
		SELECT @SQL1a = ' USE ' + @QDB + ';
		SELECT        0 as ID, ''0'' as SearchText,''0''  as SearchReplaceText
		union
		select ID, SearchText, replace(isnull(SearchReplaceText,''''), '','', '', '') from [ProductSearch] (nolock)  where 1=1'

		IF (ISNULL(CAST(@ProductReplaceSearchText AS NVARCHAR(250)), '') <> '')
			SELECT @SQL1a += ' And [SearchText]=@p_SearchText'

		EXEC SP_EXECUTESQL @SQL1a, N'@p_SearchText NVARCHAR(250)', @p_SearchText = @ProductReplaceSearchText

		RETURN
	END

	/* TRANTYPE 3 - ÜRÜN PROMOSYONLARI: @ProductID için aktif, süresi geçmemiş promosyonları (tip, değer, para birimi) döner. */
	IF @Trantype = 3
	BEGIN
		SELECT @SQLPromotion = ' USE ' + @QDB + ';'

		SELECT @SQLPromotion += 
			'
			SELECT DISTINCT
				Promotions.PromotionID,
				Promotions.Description,
				PromotionDetail.ProductID,
				PromotionDetail.MinQuantity,
				PromotionDetail.MaxQuantity,
				case
					when PromotionTypeID<>2 then CAST(cast(PromotionDetail.PromotionValue AS float) AS NVARCHAR)
					when PromotionTypeID = 2 and Currency.CurrencyID<>1 then CONCAT(CAST((cast(PromotionDetail.PromotionValue AS float)*Currency.SalePrice)AS nvarchar), '' '')
					when PromotionTypeID = 2 and Currency.CurrencyID = 1 then CONCAT(CAST((cast(PromotionDetail.PromotionValue AS float)*Currency.SalePrice)AS nvarchar), '' '')
				end as Promotion,
				case
					when PromotionTypeID = 2 and Currency.CurrencyID=1 then Currency.CurrencyToken
					when PromotionTypeID = 2 and Currency.CurrencyID<>1 then ''TL'' 
					else ''''
				end as CurrencyToken,
				PromotionDetail.PromotionValue,
				Promotions.StartDate,
				Promotions.EndDate,
				Promotions.PromotionTypeID
			FROM
				Promotions (NOLOCK)
				INNER JOIN PromotionDetail (NOLOCK) ON Promotions.PromotionID=PromotionDetail.PromotionID
				LEFT JOIN Product (NOLOCK) ON Product.ProductID = PromotionDetail.ProductID
				LEFT JOIN Price (nolock) ON Price.ProductID=Product.ProductID
				LEFT JOIN Currency (NOLOCK) ON Currency.CurrencyID=Price.CurrencyID
			WHERE
				GETDATE() BETWEEN StartDate AND EndDate
				AND Promotions.Active=1
				AND (iif(Promotions.PromotionCount=0,1,Promotions.PromotionCount)-isnull(Promotions.UsedQuantity,0))>0
				and Promotions.PromotionTypeID<>5
				AND PromotionDetail.ProductID=' 
			+ CAST(@ProductID AS NVARCHAR(10)) + '
'

		EXEC SP_EXECUTESQL @SQLPromotion

		RETURN
	END

	SET @CustomerDiscount1 = isnull(@CustomerDiscount1, 0)
	SET @CustomerDiscount2 = isnull(@CustomerDiscount2, 0)
	SET @CustomerDiscount3 = isnull(@CustomerDiscount3, 0)

	/* müşteri temsilcisi ise log atmaya gerek yok çünkü çok fazla müşteri girip değiştirdiği için çok fazla arama yamış gibi oluyor */
	IF isnull(@UserAccountID, '') = ''
		SET @LogStart = 1
	ELSE
		SET @LogStart = 0

	IF @LogStart = 1
	BEGIN
		BEGIN TRY
			DECLARE @BlacklistCountTime_ DATETIME = getdate()

			/* NOT: Kara liste (blacklist) kontrolü - 50001 hatasında arama engellenir. @LanguageCode_ sabit 'TR' gönderiliyor. */
			EXEC _ShopProMain.._SubProcBlackListCheck @DBName_ = @DBName
				,@LanguageCode_ = 'TR'
				,@CustomerID = @CustomerID
				,@CompanyID = 0
				,@IPAddress = @IPAddress
				,@ServiceName = '2';
		END TRY
		BEGIN CATCH
			IF ERROR_NUMBER() = 50001
			BEGIN
				DECLARE @Errcode NVARCHAR(4000) = ERROR_MESSAGE();
				THROW 60000, @Errcode, 1; /* 60000 UIda gözükmesi gereken hatayı temsil ediyor */
				RETURN;
			END
		END CATCH;
	END

	/*ParamSLQ BEGIN*/
	DECLARE @ParamSql AS NVARCHAR(max)

	SET @ParamSql = 'USE ' + @QDB + ';'

	IF CAST(@CustomerID AS NVARCHAR(50)) <> '00000000-0000-0000-0000-000000000000'
		OR (
			@FromJson = 1
			AND isnull(@CompanyID, 0) > 0
			)
	BEGIN
		SET @ParamSql += 
			'	select @NoTax=Cast(IIF(ISNULL(Company.NoTax,0)=1,1,0) as bit) ,@ParameterSoftware=ISNULL(Company.ParameterSoftware,0),@ParameterCompany=ISNULL(ParameterCompany,0), 
	@CustomerDiscount=CAST( (1-(1 - (CAST(iif(Customer.CustomerRole=1 and isnull(Customer.ExtraDiscount,0)>0,isnull(Customer.ExtraDiscount,0),isnull(Company.Discount,0)) AS DECIMAL(18, 2)) / 100)) * (1 + (CAST(ISNULL(Customer.IncreaseRate, 0) AS DECIMAL(18, 2)) / 100)) * (1 + (ISNULL(Customer.ExtraIncreaseRate, 0)  / 100)))*100 AS DECIMAL(18, 2))
	,@CustomerExtraDiscount=Customer.ExtraDiscount, @CustomerDiscount1=Company.CustomerDiscount1,@CustomerDiscount2=Company.CustomerDiscount2,@CustomerDiscount3=iif(company.ParameterCompany&power(2,9)=power(2,9),0,isnull(Company.CustomerDiscount3,0)),@CustomerDiscountID=Company.CustomerDiscountID,@ParameterCustomer=Customer.ParameterCustomer,@ParameterCustomerGroup=Customer.ParameterCustomerGroup,@CompanyCurrencyID=Company.CompanyCurrencyID, @CustomerGroupDiscount=0, '

		IF (@ConsumerPrice = 1)
			SET @ParamSql += '	@CustomerGroupID=(select top 1 CustomerGroupID from CustomerGroup (nolock) where CustomerGroupName = ''perakendesatis''), '
		ELSE
			SET @ParamSql += '	@CustomerGroupID=customer.CustomerGroupID, '

		SET @ParamSql += '	
			@CustomerGroupIDs=Company.CustomerGroupIDs
			,@PriceCode=IIF(Isnull(Company.ParrentCompanyID,0) =0,Null,Company.PriceCode)
			,@ParamUsingCompanyBrand=Company.ParamUsingCompanyBrand
	from customer (nolock) Left join Company (nolock) on Company.CompanyID=Customer.CompanyID '

		IF (
				@FromJson = 1
				AND isnull(@CompanyID, 0) > 0
				) /* ferit ekledi, xml dışa aktarırken cari bazlı çapraz iskonto yansıması için (buca )*/
			SET @ParamSql += '	where Customer.CustomerID = (select top 1 CustomerID from Customer where CompanyID=' + cast(@CompanyID AS NVARCHAR) + ')'
		ELSE
			SET @ParamSql += '	where Customer.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
	END
	ELSE
	BEGIN
		SET @ParamSql += '	select top 1 @CustomerGroupID=CustomerGroupID from CustomerGroup (nolock) where isDefault=1'
	END

	DECLARE @PriceCode NVARCHAR(200)
	DECLARE @ParamUsingCompanyBrand INT
	DECLARE @retval1 INT
		,@retval2 INT
		,@Retval3 INT
		,@Retval4 INT
		,@Retval5 INT
		,@Retval6 DECIMAL(18, 2)
		,@Retval7 DECIMAL(18, 2)
		,@Retval8 DECIMAL(18, 2)
		,@Retval9 DECIMAL(18, 2)
		,@Retval10 DECIMAL(18, 2)
		,@retval11 INT
		,@Retval12 DECIMAL(18, 6)
		,@Retval13 DECIMAL(18, 6)
		,@Retval14 DECIMAL(18, 6)
		,@Retval15 NVARCHAR(400)
		,@Retval16 NVARCHAR(200)
		,@Retval17 NVARCHAR(200)
		,@retval35 INT
		,@retval36 DATETIME
		,@retval37 NVARCHAR(200)
		,@retval38 NVARCHAR(200)

	EXEC sp_executesql @ParamSql
		,N'
		@ParameterCustomer int  OUTPUT,
		@ParameterCompany int  OUTPUT,
		@ParameterSoftware int  OUTPUT,
		@CustomerDiscountID int  OUTPUT,
		@ParameterCustomerGroup int  OUTPUT,
		@CustomerDiscount decimal(18,2)  OUTPUT,
		@CustomerExtraDiscount  decimal(18,2)  OUTPUT,
		@CustomerDiscount1  decimal(18,2)  OUTPUT,
		@CustomerDiscount2  decimal(18,2)  OUTPUT,
		@CustomerDiscount3  decimal(18,2)  OUTPUT,
		@CompanyCurrencyID int OUTPUT,
		@CustomerGroupID  int  OUTPUT,
		@NoTax int OUTPUT,
		@CustomerGroupDiscount  decimal(18,2)  OUTPUT,
		@CustomerGroupIDs  nvarchar(200)  OUTPUT,
		@PriceCode  nvarchar(200)  OUTPUT,
		@ParamUsingCompanyBrand  int  OUTPUT,
		@BlacklistCounter int OUTPUT,
		@BlacklistCountTime datetime OUTPUT,
		@BlacklistDbName nvarchar(150) OUTPUT,
		@BlacklistIpAddress nvarchar(200) OUTPUT
		'
		,@ParameterCustomer = @retval1 OUTPUT
		,@ParameterCompany = @retval2 OUTPUT
		,@ParameterSoftware = @retval3 OUTPUT
		,@CustomerDiscountID = @retval4 OUTPUT
		,@ParameterCustomerGroup = @retval5 OUTPUT
		,@CustomerDiscount = @retval6 OUTPUT
		,@CustomerExtraDiscount = @retval7 OUTPUT
		,@CustomerDiscount1 = @retval8 OUTPUT
		,@CustomerDiscount2 = @retval9 OUTPUT
		,@CustomerDiscount3 = @retval10 OUTPUT
		,@CompanyCurrencyID = @Retval11 OUTPUT
		,@CustomerGroupID = @Retval12 OUTPUT
		,@NoTax = @retval13 OUTPUT
		,@CustomerGroupDiscount = @retval14 OUTPUT
		,@CustomerGroupIDs = @Retval15 OUTPUT
		,@PriceCode = @Retval16 OUTPUT
		,@ParamUsingCompanyBrand = @Retval17 OUTPUT
		,@BlacklistCounter = @retval35 OUTPUT
		,@BlacklistCountTime = @retval36 OUTPUT
		,@BlacklistDbName = @retval37 OUTPUT
		,@BlacklistIpAddress = @retval38 OUTPUT

	SET @ParameterCustomer = isnull(@retval1, 0);
	SET @ParameterCompany = isnull(@retval2, 0);
	SET @ParameterSoftware = isnull(@retval3, 0);
	SET @CustomerDiscountID = isnull(@retval4, 0);
	SET @ParameterCustomerGroup = isnull(@retval5, 0);
	SET @CustomerDiscount = isnull(@retval6, 0)
	SET @CustomerExtraDiscount = isnull(@retval7, 0)
	SET @CustomerDiscount1 = isnull(@retval8, 0)
	SET @CustomerDiscount2 = isnull(@retval9, 0)
	SET @CustomerDiscount3 = isnull(@retval10, 0)
	SET @CompanyCurrencyID = isnull(@Retval11, 1)

	IF (@ConsumerPrice = 1)
		SET @CustomerGroupID = iif(isnull(@Retval12, 0) > 0, @Retval12, @CustomerGroupID)
	ELSE
		SET @CustomerGroupID = iif(isnull(@CustomerGroupID, 0) > 0, @CustomerGroupID, isnull(@Retval12, 0))

	SET @NoTax = isnull(@retval13, 0)
	SET @CustomerGroupDiscount = ISNULL(@retval14, 0)
	SET @CustomerGroupIDs = isnull(@retval15, '')
	SET @PriceCode = isnull(@retval16, '')
	SET @ParamUsingCompanyBrand = isnull(@retval17, 0)

	SET @BlacklistCounter = isnull(@retval35, 0)
	SET @BlacklistCountTime = isnull(@retval36, 0)
	SET @BlacklistDbName = isnull(@retval37, '')
	SET @BlacklistIpAddress = ISNULL(@retval38, 0)

	/* [SQLi] Company.CustomerGroupIDs veritabanından gelse de SQL'e "IN (...)" olarak eklendiği için doğrulanır */
	IF @CustomerGroupIDs COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
	BEGIN
		RAISERROR(N'Invalid data: Company.CustomerGroupIDs', 16, 1);
		RETURN;
	END
	/*ParamSLQ END*/

	DECLARE @RetailCurrencyID INT

	SET @RetailCurrencyID = @CurrencyID

	IF @CurrencyID = '-1'
		SET @CurrencyID = ISNULL(@CompanyCurrencyID, 0)

	IF (isnull(@ProductSQLType, 0) <> 0)
		SET @ProductSQLType = 4

	IF @NoTax = 1
		SET @TaxInRatio = 0

	SET @DiscountOptionString = ''
	SET @DiscountOptionString13 = ''

	IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
		SET @DiscountOptionString = '  isnull(CompanyBrandProduct.ParameterID,0)&1<>1 or  ' /* False yaprak ürün bazındaki kampyalar pasif oluyor */

	/* Sabit Fiyat indirimi kullanma */
	/* Ürün kartında Sabit fiyat, indirim oranı ve diğer indirimler aktif olsun*/
	IF CAST(@DiscountOption AS NVARCHAR) = 0
		OR CAST(@DiscountOption AS NVARCHAR) = 5
	BEGIN
		SET @DiscountOptionString = '   ((ISNULL(Price.PriceValue,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033''))  '

		IF @DBName <> 'b2byolhanendustri' /* çarpraz iskontoyu eziyordu. geçici çözüm. ismail&esra */
			set @DiscountOptionString += ' or isnull(Price.CompanyID,0)>0 '

		set @DiscountOptionString += ')  '   /* dış parantezi kapat */

		SET @DiscountOptionString13 = ' not '
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 1
		SET @DiscountOptionString = '1<>1  '
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 2
		AND @ParameterSoftware <> 0
	BEGIN
		SET @DiscountOptionString = 'isnull(Discount.Discount1,0)=0  '
		SET @DiscountOptionString13 = 'not ' /* ferit ekledi (ahi ottoman için) */
	END
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 3 /* Y3k */
		SET @DiscountOptionString = ' isnull(Price.PriceRatio,0)=0   '
	ELSE IF CAST(@DiscountOption AS NVARCHAR) = 4 /* Aksay */
		SET @DiscountOptionString = ' ISNULL(Price.PriceValue, 0) > 0   '
	ELSE
		SET @DiscountOptionString = ' 1=1 '

	IF @ParameterCompany & 1 = 1
	BEGIN
		SET @DiscountOptionString = ' 1=1'
		SET @DiscountOptionString13 = '' /* Kampanya İndirminden Yararlanmasın */
	END

	IF @PlatformID = 0
		SET @PlatformID = 1
	/* Login olmadan ve Kurumsal sit ise ürün göstrme */
	ELSE IF (@PlatformID & 4 = 4)
		AND @CompanyID = 0 /* İstanbul Traktör gibi b2b ve kurumsal */
	BEGIN
		SET @ProductSQLType = 3 /* demeki kurumsal site */
		SET @PlatformID = 4
	END
	ELSE IF @PlatformID & 1 = 1
		AND @CompanyID <> 0
		SET @PlatformID = 1
	ELSE IF @PlatformID & 2 = 2
		AND @CompanyID <> 0
		SET @PlatformID = 2
	ELSE IF @PlatformID & 2 = 2
		AND @CompanyID = 0
		SET @ParameterSoftware = 0

	/* Ürünleri Gizle */
	IF @DoNotShowPrice = 2
		OR (
			@DoNotShowPrice = 1
			AND CAST(@CustomerID AS NVARCHAR(50)) = '00000000-0000-0000-0000-000000000000'
			) /* demkki fiyatları gizle */
		SET @ProductSQLType = 3

	/*Statik Duruma Göre Geçilen Degerler Bitişi*/
	DECLARE @SQLSIMULASYON VARCHAR(MAX)
	DECLARE @SQLTMPTABLEKONTROL VARCHAR(MAX)
	DECLARE @SQLGIRISDEGISKENLER VARCHAR(MAX)

	IF (@RowStartIndex = 0)
		SET @RowStartIndex = 1

	SET @SQLGIRISDEGISKENLER = 'USE ' + @QDB + ';
			declare @CurrencyID int = ' + CAST(@CurrencyID AS NVARCHAR(2)) + '
			declare @CountProductIDs int=0
			declare @Saleprice float=0
			declare @CurrencyTokenChanged NVARCHAR(3)
			if @CurrencyID<>0
				select @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken from Currency (nolock) where CurrencyID=@CurrencyID

			if isnull(@Saleprice,0)=0
				set @Saleprice=1			
			'
	SET @SQLTMPTABLEKONTROL = '
			IF OBJECT_ID(''tempdb..#PROVA'') IS NOT NULL DROP TABLE #PROVA
			IF OBJECT_ID(''tempdb..#TBLGERCEK'') IS NOT NULL DROP TABLE #TBLGERCEK
			'
	/*
		Simülasyon Sorgunun Yapıldı Bölüm Başlangıcı
	*/
	SET @SQLSIMULASYON = ';'

	IF ISNULL(@ProductID, '') = ''
		AND ISNULL(@CategoryID, 0) = 0
		AND @Season IS NULL
		AND isnull(@BrandID, 0) = 0
		AND @ProductPropBrandID IS NULL
		AND @BrandIDValues = ''
		AND isnull(@WidthID, '') = ''
		AND isnull(@SeoTagID, '') = ''
	BEGIN
		SET @Top = 200
	END
	ELSE IF ISNULL(@ProductID, '') = ''
		AND ISNULL(@CategoryID, 0) = 0
		AND ISNULL(@BrandID, 0) = 0
		AND ISNULL(@VariationValueIDS, '') <> ''
		AND ISNULL(@FilterValueIDS, '') <> ''
		RETURN

	SET @SQLSIMULASYON += ' SELECT  '

	/* Category, Brand vs gibi aramalarda top 200 değer getirmesi için */
	IF (ISNULL(@Top, 0) > 0)
		AND ISNULL(@FilterValueIDS, '') = ''
		SELECT @SQLSIMULASYON += ' Top ' + CAST(@Top AS NVARCHAR)

	SELECT @SQLSIMULASYON += ' Product.ProductID,'

	SELECT @SQLSIMULASYON += ' Null as RowNumber,'

	IF (@ProductSQLType = 3)
		SELECT @SQLSIMULASYON += ' 0 as SalePrice,0 as ExchangePrice,'''' as CurrencyToken,'''' as RetailPriceCurrencyToken,0 as CurrencyID,'''' as CurrencyTokenChanged,'''' as  CurrencyTokenNormal '
	ELSE IF @RetailCurrencyID = - 1
		SELECT @SQLSIMULASYON += 'Currency.SalePrice, @Saleprice as ExchangePrice,@CurrencyTokenChanged as CurrencyTokenChanged, @CurrencyTokenChanged as CurrencyToken,@CurrencyTokenChanged as RetailPriceCurrencyToken,Currency.CurrencyID,Currency.CurrencyToken AS CurrencyTokenNormal'
	ELSE IF @CurrencyID <> 0
		SELECT @SQLSIMULASYON += 'Currency.SalePrice, @Saleprice as ExchangePrice,@CurrencyTokenChanged as CurrencyTokenChanged, @CurrencyTokenChanged as CurrencyToken,RetailPriceCurrency.CurrencyToken as RetailPriceCurrencyToken,Currency.CurrencyID,Currency.CurrencyToken AS CurrencyTokenNormal'
	ELSE
		SELECT @SQLSIMULASYON += ' Currency.SalePrice,Currency.SalePrice as ExchangePrice,Currency.CurrencyToken,RetailPriceCurrency.CurrencyToken as RetailPriceCurrencyToken,Currency.CurrencyID,Currency.CurrencyToken as CurrencyTokenChanged,Currency.CurrencyToken AS CurrencyTokenNormal '

	IF (@ProductSQLType = 4) /* Standart Seçim */
	BEGIN
		SELECT @SQLSIMULASYON += '
			,Price.Main
			,Price.MultiPrice
			,Price.ProductVariationID
			,isnull(Price.RegionID,0) as RegionID,isnull(Price.CompanyID,0) as CompanyID, Price.CustomerGroupID,ISNULL(Price.PriceID,0) as PriceID,Price.Price*currency.SalePrice as ActualPrice,'

		IF @RetailCurrencyID = - 1
		BEGIN
			IF (@DBName = 'b2bsdizayn') /* onurla ferit koydu detaylı incelenecek */
				SELECT @SQLSIMULASYON += ' isnull(Product.Field3 ,(RetailPriceCurrency.saleprice /@Saleprice))  *'
			ELSE
				SELECT @SQLSIMULASYON += ' RetailPriceCurrency.saleprice /@Saleprice *'
		END

		IF @ParameterCustomer & 512 = 512
			SELECT @SQLSIMULASYON += 'ISNULL(Price.RetailPrice,Price.Price)*0 as RetailPrice, '
		ELSE
			SELECT @SQLSIMULASYON += 'ISNULL(Price.RetailPrice,Price.Price) as RetailPrice, '

		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
			SELECT @SQLSIMULASYON += '  ISNULL(TblDepot.StockNumber,0)'
		ELSE
			SELECT @SQLSIMULASYON += '  ISNULL(Product.StockNumber, 0) '

		IF @CartTime = 1
			SELECT @SQLSIMULASYON += '- ISNULL(tbl.CartQuantity, 0) '

		SELECT @SQLSIMULASYON += '	AS StockNumber,  '

		/* İskontoları ekliyor */
		IF @ParameterSoftware = 0
		BEGIN
			SELECT @SQLSIMULASYON += '
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6,0 as CompanyDiscountID,0 as ProductDiscountID2, '

			IF @DBName = 'b2bSaygili'
				SELECT @SQLSIMULASYON += '
								0 as SDiscount1,
								0 as SDiscount2,
								0 as SDiscount3,
								0 as SDiscount4,
								0 as SDiscount5,
								'
		END
		ELSE
		BEGIN
			SELECT @SQLSIMULASYON += '
							ISNULL(Discount.CompanyID,0) as CompanyDiscountID,
							ISNULL(Discount.ProductDiscountID2,0) as ProductDiscountID2,
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount1,0)) AS Discount1,
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount2,0)) AS Discount2,
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount3,0)) AS Discount3,
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount4,0)) AS Discount4,
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount5,0)) AS Discount5, 
							IIF(' + @DiscountOptionString + ',0,isnull(Discount.Discount6,0)) AS Discount6, 
							'

			SET @FilterExpiry = 0 /*Fcs için eklendi. Saygılı B4b geçerse analiz etmek gerekir.*/

			/* Saygılı da İskontolu Fiyat gösterimi için yapıldı. */
			IF @DBName = 'b2bSaygili'
				SELECT @SQLSIMULASYON += '
								Discount.Discount1 as SDiscount1,
								Discount.Discount2 as SDiscount2,
								Discount.Discount3 as SDiscount3,
								Discount.Discount4 as SDiscount4,
								Discount.Discount5 as SDiscount5,
								'
		END

		SELECT @SQLSIMULASYON += ' IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount AS NVARCHAR(10))

		/* Discount tablosundan iskonto ekle <>0 */
		IF CAST(@ParameterSoftware AS NVARCHAR) <> 0
			SELECT @SQLSIMULASYON += ' + ISNULL(Discount.AdditionalDiscount,0) '

		SELECT @SQLSIMULASYON += ' ) AS Discount7, '

		SELECT @SQLSIMULASYON += '
			IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount1 AS NVARCHAR(10)) + ') AS Discount8,
			IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount2 AS NVARCHAR(10)) + ') AS Discount9, '

		IF @ParameterCompany & power(2, 9) = power(2, 9)
			SELECT @SQLSIMULASYON += ' 0 AS Discount10, '
		ELSE
			SELECT @SQLSIMULASYON += '
			IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount3 AS NVARCHAR(10)) + ') AS Discount10, '

		/* Marka iskonto */
		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 31) = power(CONVERT(BIGINT, 2), 31)
			AND @DBName != 'b2bsaygili'
			SELECT @SQLSIMULASYON += '
			IIF(' + @DiscountOptionString + ',0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11,'
		ELSE
			SELECT @SQLSIMULASYON += '
			IIF(' + @DiscountOptionString + ',0,0) AS Discount11,'

		SELECT @SQLSIMULASYON += ' IIF(' + @DiscountOptionString + ',0,0) AS Discount12,
			 IIF( ' + @DiscountOptionString13 + @DiscountOptionString + ',0,cast(isnull(Price.PriceRatio,0) as decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) AS Discount13, '

		IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
			SELECT @SQLSIMULASYON += 'cast(isnull(iif(PromotionTypeID in (1,2,6),0,promotion.promotiondiscount), 0) as decimal(18,2))AS Discount14,'
		ELSE IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 31) = power(CONVERT(BIGINT, 2), 31)
			AND @DBName != 'b2bsaygili'
			SELECT @SQLSIMULASYON += '
			IIF(' + @DiscountOptionString + ',0,isnull(CompanyBrandCategory.BrandDiscount1,0)) AS Discount14,'
		ELSE
			SELECT @SQLSIMULASYON += 'IIF(' + @DiscountOptionString + ',0,0) AS Discount14,'

		/*Price BEGIN*/
		SELECT @SQLSIMULASYON += ' ISNULL(CAST('

		IF @CurrencyID <> 0
			SELECT @SQLSIMULASYON += ' Currency.saleprice /@Saleprice *'

		SELECT @SQLSIMULASYON += ' iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

		IF @ParameterCompany & 1 = 1
			SELECT @SQLSIMULASYON += ' and 1<>1 '
		ELSE IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
			SELECT @SQLSIMULASYON += ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and ' + CAST(@ParameterCompany AS NVARCHAR(10)) + '&1<>1'

		SELECT @SQLSIMULASYON += ',Price.PriceValue,isnull(Price.Price,0)) *' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))

		IF @TaxInRatio = 1
			OR @TaxInRatio = 2
			SELECT @SQLSIMULASYON += '*(Product.TaxRatio+100)/100 '

		IF @ParameterCustomer & 4 = 4
			SELECT @SQLSIMULASYON += '   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),0)*0 as Price,
						'
		ELSE
			SELECT @SQLSIMULASYON += '   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),0) as Price,
						'
		/*Price END*/

		/*Purchase BEGIN*/
		SELECT @SQLSIMULASYON += ' ISNULL(CAST('

		IF @CurrencyID <> 0
			SELECT @SQLSIMULASYON += ' Currency.saleprice /@Saleprice *'

		SELECT @SQLSIMULASYON += ' iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

		IF @ParameterCompany & 1 = 1
			SELECT @SQLSIMULASYON += ' and 1<>1 '
		ELSE IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
			SELECT @SQLSIMULASYON += ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and ' + CAST(@ParameterCompany AS NVARCHAR(10)) + '&1<>1'

		SELECT @SQLSIMULASYON += ',Price.PriceValue,isnull(Price.PurchasePrice,0)) *' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))

		IF @TaxInRatio = 1
			OR @TaxInRatio = 2
			SELECT @SQLSIMULASYON += '*(Product.TaxRatio+100)/100 '

		SELECT @SQLSIMULASYON += '   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),0) as PurchasePrice,
						'
		/*Purchase END*/

		/*PriceWithOrWithoutTax BEGIN*/
		SELECT @SQLSIMULASYON += ' ISNULL(CAST('

		IF @CurrencyID <> 0
			SELECT @SQLSIMULASYON += ' Currency.saleprice /@Saleprice *'

		SELECT @SQLSIMULASYON += ' iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

		IF @ParameterAdmin & power(2, 29) = POWER(2, 29)
			SELECT @SQLSIMULASYON += ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and ' + CAST(@ParameterCompany AS NVARCHAR(10)) + '&1<>1'

		SELECT @SQLSIMULASYON += ',Price.PriceValue,isnull(Price.Price,0)) *' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))

		IF @TaxInRatio = 0
			OR @TaxInRatio = 3
			SELECT @SQLSIMULASYON += '*(Product.TaxRatio+100)/100 '

		SELECT @SQLSIMULASYON += '   AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),0) as PriceWithOrWithoutTax, '
		/*PriceWithOrWithoutTax END*/

		SELECT @SQLSIMULASYON += ' Price.PriceValue,
				Price.PriceStartDate,
				Price.PriceEndDate,
				Price.PriceCode,
				Price.FixedPurchaseCount,
				Price.PackageID,
				Price.MinQuantity,
				Price.MaxQuantity '
	END
	ELSE IF (@ProductSQLType = 3)
	BEGIN
		SELECT @SQLSIMULASYON += '
			,1 as Main
			,Null as RegionID
			,Null as CompanyID
			,0 MultiPrice
			,0 as RetailPrice
			,isnull(Product.StockNumber,0) as StockNumber
			,0 as Price 
			,Null as ActualPrice 
			,Null as CustomerGroupID
			,0 as PriceID
			,NULL as CompanyDiscountID
			,0 AS ProductDiscountID2
			,0 as Discount1
			,0 as Discount2
			,0 as Discount3
			,0 as Discount4
			,0 as Discount5
			,0 as Discount6
			,0 as Discount7
			,0 as Discount8
			,0 as Discount9
			,0 as Discount10
			,0 as Discount11
			,0 as Discount12
			,0 as Discount13
			,0 as Discount14
		'
	END

	IF @Trantype <> 25
	BEGIN
		IF ISNULL(@CategoryID, 0) <> 0
			SELECT @SQLSIMULASYON += ', ProductCategory.Productsortno '
		ELSE
			SELECT @SQLSIMULASYON += ', 0 as Productsortno  '

		IF @ProductPropModelID IS NOT NULL
			OR @ProductPropBrandID IS NOT NULL
			OR @ProductPropYearID IS NOT NULL
			SELECT @SQLSIMULASYON += ' , ProductPropBrand.Name as PropBrandName, ProductPropModel.Name as PropModelName ';

		IF ISNULL(@CategoryID, 0) <> 0
			SELECT @SQLSIMULASYON += ' ,Category.CategoryID'

		/*Sorgu Türüne Göre İlişkiler Belirleniyor...*/
		IF @Trantype = 500
			AND ISNULL(@CategoryID, 0) = 0
			SELECT @SQLSIMULASYON += ',(select top 1 CategoryID from ProductCategory (nolock) where ProductID=Product.ProductID) as CategoryID'
	END /* trantype <>25 */

	SELECT @SQLSIMULASYON += ' ,PaymentRecordID INTO #PROVA From Product (nolock)  '

	DECLARE @Counter AS NVARCHAR(20)

	/* Sorgu Tipine Göre İlişkisi Ayarlanıyor */
	IF (@ProductSQLType = 4) /* Liste Fiyatı */
	BEGIN
		/*Ürün Detayda varyasyon fiyatları için ProductVariation table için join yapılıyor.*/
		IF @Trantype = 500
			AND @ParameterProductDetail2 & 32 = 32
			SELECT @SQLSIMULASYON += ' 
		inner join ProductVariation (nolock) on Product.ProductID=ProductVariation.ProductID and ProductVariation.VariationID<>0 
		inner JOIN Price (nolock) ON Price.ProductVariationID = ProductVariation.ProductVariationID
		'
		ELSE
		BEGIN
			SELECT @SQLSIMULASYON += '  inner JOIN Price (nolock) ON Price.ProductID = Product.ProductID  '
			IF @DBName = 'b2bwindoform' and @Trantype <> 501
				SELECT @SQLSIMULASYON += '
					and Price.main=1
				'

			IF @Trantype <> 500
				AND @Trantype <> 501
				AND nullif(@PriceCode, '') IS NULL /* multiprice gösterimi değil ve alt bayi değilse */
				SELECT @SQLSIMULASYON += ' and Main=1 '
		END

		/* kayalar kimya için yapıldı bağlantılı fiyat tanım ise o fiyatları görsün */
		/* [SQLi] PriceCode (Company tablosundan) parametre olarak gider */
		IF NOT nullif(@PriceCode, '') IS NULL
			SELECT @SQLSIMULASYON += ' and Price.PriceCode = @p_PriceCode '

		/* [SQLi] CustomerGroupIDs yukarıda rakam/virgül olarak doğrulandı */
		IF NOT nullif(@CustomerGroupIDs, '') IS NULL
			SELECT @SQLSIMULASYON += ' and Price.CustomerGroupID in (' + CAST(@CustomerGroupIDs AS NVARCHAR(200)) + ')'
		ELSE IF Isnull(@CustomerGroupID, 0) <> 0
			SELECT @SQLSIMULASYON += ' and Price.CustomerGroupID=' + CAST(@CustomerGroupID AS NVARCHAR(26))

		IF NOT nullif(@CompanyID, 0) IS NULL
			SELECT @SQLSIMULASYON += ' 
			AND (
				Price.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(200)) + '
				OR (
					ISNULL(Price.CompanyID,0) = 0
					AND NOT EXISTS
					(
						SELECT 1
						FROM Price px WITH (NOLOCK)
						WHERE px.ProductID = Price.ProductID
						  AND px.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(200)) + '
						  and px.CustomerGroupID = Price.CustomerGroupID
					)
				)
			)
			'

		/* Cari bazlı , ürün , marka, depo gizleme yapısı */
		IF (
				(
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
		BEGIN
			SELECT @SQLSIMULASYON += ' INNER JOIN (SELECT S.ProductID, SUM(ISNULL(S.StockNumber, 0) - ISNULL(S.StockNumberBuffer, 0)) AS StockNumber FROM Stock AS S WITH (NOLOCK) WHERE 1 = 1';

			IF ISNULL(@ProductID, '') <> ''
				SELECT @SQLSIMULASYON += ' AND S.ProductID IN (' + CAST(@ProductID AS NVARCHAR(MAX)) + ')';

			SELECT @SQLSIMULASYON += '  AND  EXISTS    (
				SELECT 1
				FROM Depot AS D WITH (NOLOCK)
				WHERE D.DepotID = S.DepotID
				  AND (D.Active = 1 OR D.Active IS NULL)
			'

			IF isnull(@UserAccountID, '') = '' and (@ParameterAdmin & power(2, 10) = POWER(2, 10)) /* bölgesel stok: müşteri temsilcisi tüm stokları görsün*/
				SELECT @SQLSIMULASYON += '
				  AND (ISNULL(D.ParameterDepot, 0) & 16) = 0
				  AND EXISTS
				  (
					  SELECT 1
					  FROM Company AS C WITH (NOLOCK)
					  WHERE C.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(20)) + '
						AND
						(
							ISNULL(C.RegionID, 0) = 0
							OR EXISTS
							(
								SELECT 1
								FROM STRING_SPLIT(D.RegionID, '','') AS R
								WHERE TRY_CAST(LTRIM(RTRIM(R.value)) AS INT) = C.RegionID
							)
						)
				  )'

			SELECT @SQLSIMULASYON += ')'

			IF @ParamUsingCompanyBrand = 1
				SELECT @SQLSIMULASYON += ' AND NOT EXISTS (SELECT 1 FROM CompanyBrand AS CB WITH (NOLOCK) WHERE CB.DepotID = S.DepotID AND CB.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(20)) + ')';

			IF ISNULL(@DepotID, '') <> ''
				SELECT @SQLSIMULASYON += ' AND S.DepotID IN (' + @DepotID + ')';

			IF ISNULL(@DepotID, '') <> '' and @FromJson = 1 and @ParameterXml & power(2, 3) = POWER(2, 3)
				SELECT @SQLSIMULASYON += '	and StockNumber>0'

			SELECT @SQLSIMULASYON += ' GROUP BY S.ProductID) AS tblDepot ON tblDepot.ProductID = Product.ProductID';
		END
	END

	IF (@ProductSQLType = 4) /* Standart Seçim */
		SELECT @SQLSIMULASYON += '	 INNER JOIN Currency (nolock) ON Currency.CurrencyID = Price.CurrencyID 
									 INNER join Currency (nolock) as RetailPriceCurrency on RetailPriceCurrency.CurrencyID=ISNULL(Price.RetailPriceCurrencyID,Currency.CurrencyID)				 	
		'

	IF (@UserAccountID = '')
	BEGIN
		/* Ürün Gizleme */
		IF @ParameterAdmin & power(2, 20) = POWER(2, 20)
			SELECT @SQLSIMULASYON += ' Left join CompanyBrand (nolock) as CompanyBrandProduct on Product.ProductID=CompanyBrandProduct.ProductID AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)

		/* Marka Gizleme */
		IF @ParameterAdmin & power(2, 19) = POWER(2, 19)
			SELECT @SQLSIMULASYON += ' Left join CompanyBrand (nolock) as CompanyBrandBrand on Product.BrandID=CompanyBrandBrand.BrandID AND CompanyBrandBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)
	END

	/* Marka ve kategory bazli indirim Firma Marka indirim yapısı */
	IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 31) = power(CONVERT(BIGINT, 2), 31)
	BEGIN
		SELECT @SQLSIMULASYON += ' Left join CompanyBrand (nolock) on Product.BrandID=CompanyBrand.BrandID AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)

		SELECT @SQLSIMULASYON += ' 
	Left join ProductCategory (nolock) on  ProductCategory.ProductID=Product.ProductID 
	LEFT JOIN CompanyBrand (nolock) as CompanyBrandCategory
	ON ProductCategory.CategoryID = CompanyBrandCategory.CategoryID  and CompanyBrandCategory.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
	END

	IF ISNULL(@RelType, 0) <> 0
		/* NOT: ProductRelated tablosu bu sorguda hiç JOIN edilmiyor; @RelType <> 0 gelirse sorgu hata verir. Davranış korunmuştur. */
		SELECT @SQLSIMULASYON += ' and ProductRelated.RelType=' + CAST(@RelType AS NVARCHAR)

	/* [SQLi] Tedarikçi adı parametre olarak gider */
	IF (ISNULL(@SupplierName, '') <> '')
		SELECT @SQLSIMULASYON += '	INNER JOIN ProductSupplier (nolock) ON  ProductSupplier.ProductID = Product.ProductID  
									INNER JOIN Supplier (nolock) ON Supplier.SupplierID = ProductSupplier.SupplierID       And Supplier.SupplierName = @p_SupplierName  '

	IF ISNULL(@CategoryID, 0) <> 0
		SELECT @SQLSIMULASYON += ' INNER JOIN ProductCategory (nolock) ON Product.ProductID = ProductCategory.ProductID
              INNER JOIN Category (nolock) ON ProductCategory.CategoryID = Category.CategoryID  '
	ELSE IF ISNULL(@SeoTagID, 0) <> 0
		SELECT @SQLSIMULASYON += ' INNER JOIN ProductSeoTag (nolock) ON Product.ProductID = ProductSeoTag.ProductID and  ProductSeoTag.SeoTagID= ' + CAST(@SeoTagID AS NVARCHAR(1000))

	IF (@ProductType = 3)
		SELECT @SQLSIMULASYON += ' INNER JOIN ProductTireSize (nolock) ON Product.ProductID=ProductTireSize.ProductID ';

	/* Model-Marka-Yıl ve Motor arama */
	IF @ProductPropModelID IS NOT NULL
		OR @ProductPropBrandID IS NOT NULL
		SELECT @SQLSIMULASYON += ' INNER JOIN ProductPropSizeRelation (nolock) ON Product.ProductID=ProductPropSizeRelation.ProductID 
								  INNER JOIN ProductProp (nolock) AS ProductPropBrand ON ProductPropSizeRelation.ProductPropBrandID=ProductPropBrand.ProductPropID and ProductPropBrand.ProductPropType=1
								  INNER JOIN ProductProp (nolock) as ProductPropModel ON ProductPropSizeRelation.ProductPropModelID=ProductPropModel.ProductPropID and ProductPropModel.ProductPropType=2	';

	IF @ProductPropYearID IS NOT NULL
		SELECT @SQLSIMULASYON += '  INNER JOIN ProductProp (nolock) as ProductPropYear ON ProductPropSizeRelation.ProductPropYearID=ProductPropYear.ProductPropID	and ProductPropYear.ProductPropType=4 '

	IF @ProductPropMotorID IS NOT NULL
		SELECT @SQLSIMULASYON += ' INNER JOIN ProductProp (nolock) as ProductPropMotor ON ProductPropSizeRelation.ProductPropMotorID=ProductPropMotor.ProductPropID and ProductPropMotor.ProductPropType=5'

	/* [SQLi] @FilterValue yukarıda kara liste kontrolünden geçti */
	IF (ISNULL(@FilterValue, '') <> '')
		SELECT @SQLSIMULASYON += ' ' + @FilterValue + ' '

	/* Çapraz İskonto */
	IF @ParameterSoftware <> 0
		AND @ProductSQLType = 4
	BEGIN
		/* ProductDiscount1 ve ProductDiscount2 yapısını kullanan firmalar */
		IF @ParameterAdmin & power(2, 30) = power(2, 30)
		BEGIN
			SELECT @SQLSIMULASYON += '  LEFT JOIN Discount (nolock) ON ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL									(Discount.ProductDiscountID, 0))
											AND ISNULL(Product.ProductDiscountID2, 0) = IIF(ISNULL(Discount.ProductDiscountID, 0) <> 0, ISNULL(Discount.ProductDiscountID2, ISNULL(Product.ProductDiscountID2, 0)), ISNULL(Discount.ProductDiscountID2, 0)) '

			SELECT @SQLSIMULASYON += '	AND ISNULL(Discount.CompanyID, 0) = IIF (ISNULL(Discount.CompanyID, 0) <> 0,' + CAST(@CompanyID AS NVARCHAR) + ',ISNULL(Discount.CompanyID, 0))
											AND ISNULL(Discount.CustomerDiscountID, 0) = IIF (ISNULL(Discount.CustomerDiscountID, 0) <> 0,
											IIF(ISNULL(Discount.CompanyID, 0) <> 0,ISNULL(Discount.CustomerDiscountID, 0),	' + CAST(@CustomerDiscountID AS NVARCHAR) + ')
											,ISNULL(Discount.CustomerDiscountID, 0))'
		END
		ELSE
		BEGIN
			SELECT @SQLSIMULASYON += '  
					LEFT JOIN    Discount (nolock) ON Product.ProductDiscountID= Discount.ProductDiscountID '

			SELECT @SQLSIMULASYON += '   and (Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)

			SELECT @SQLSIMULASYON += '   or Discount.CompanyID=' + CAST(@CompanyID AS NVARCHAR) + ')'

			IF (
					isnull(@CustomerDiscountID, 0) = 0
					AND @ParameterSoftware & 2 <> 2
					)
				SELECT @SQLSIMULASYON += ' and 1=2'
		END
	END
	ELSE
	BEGIN
		SELECT @SQLSIMULASYON += '  
					LEFT JOIN    Discount (nolock) ON Product.ProductDiscountID= Discount.ProductDiscountID and 1=2 '
		/*ferit 1=2 yaptı, paramatersoftware olmayanlarda sıkıntı çıkıyor.*/
	END

	IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
		SELECT @SQLSIMULASYON += '	left join 
							(
							select 
								promotiondetail.promotionvalue promotiondiscount,
								promotiondetail.productID,
								PromotionTypeID
							from
							promotions (nolock)
							inner join promotiondetail (nolock) on promotiondetail.promotionID=promotions.PromotionID 
							where promotions.active=1
							)promotion on promotion.productID=product.ProductID
					'

	/* Sepette ki ürün adetine göre stok güncellemek için */
	IF @carttime = 1
		SELECT @SQLSIMULASYON += '	Left join (select CartDetail.Quantity as CartQuantity,ProductID from CartDetail (nolock) where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()
									) as tbl on Product.ProductID = tbl.ProductID '
	ELSE
		SELECT @SQLSIMULASYON += ' '

	SELECT @SQLSIMULASYON += ' WHERE  (isnull(Product.PlatformID,0)=0 or ( Product.PlatformID & ' + CAST(@PlatformID AS NVARCHAR(2)) + '<>' + CAST(@PlatformID AS NVARCHAR(2)) + ')) and  (Product.Active=1 and isnull(Product.Deleted,0)=0) '

	IF ISNULL(@ProductID, '') <> ''
		SELECT @SQLSIMULASYON += ' and  Product.ProductID in (' + CAST(@ProductID AS NVARCHAR(max)) + ')'

	IF CAST(ISNULL(@RegionID, 0) AS NVARCHAR(26)) <> 0
		SELECT @SQLSIMULASYON += ' and ( RegionID=' + CAST(ISNULL(@RegionID, 1) AS NVARCHAR(26)) + ' or   Price.CompanyID=' + CAST(@CompanyID AS NVARCHAR(26)) + ')'

	/* Anasayfa ürünler için */
	IF @Mainpage = 1
		SELECT @SQLSIMULASYON += '
			and isnull(Product.Mainpage,0)=1 '

	IF (@UserAccountID = '')
	BEGIN
		/* Ürün gizleme */
		IF @ParameterAdmin & power(2, 20) = POWER(2, 20)
			SELECT @SQLSIMULASYON += '  and (CompanyBrandProduct.CompanyBrandID is null)'

		/* Marka Gizleme */
		IF @ParameterAdmin & power(2, 19) = POWER(2, 19)
			SELECT @SQLSIMULASYON += '  and (CompanyBrandBrand.CompanyBrandID is null)'
	END

	IF ISNULL(@Stock, 0) <> 0
	BEGIN
		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
			SELECT @SQLSIMULASYON += ' And ISNULL(tblDepot.StockNumber,0)>0 '
		ELSE
			SELECT @SQLSIMULASYON += ' And ISNULL(Product.StockNumber,0)>0 '
	END

	/* Varyasyon filtresi (ürün detay hariç) */
	IF (
			@VariationValueIDS <> ''
			AND 1 = 1
			AND @Trantype <> 500
			)
		SELECT @SQLSIMULASYON += ' 						
			And product.ProductID in ( select ProductID from 
			(SELECT DISTINCT ProductID FROM ProductVariation (nolock)  where VariationID<>0 And ProductVariation.VariationValueID1 in (' + @VariationValueIDS + ')
			UNION ALL
			SELECT DISTINCT ProductID FROM ProductVariation (nolock)  where VariationID<>0 And ProductVariation.VariationValueID2 in (' + @VariationValueIDS + ')
			) 
			as tblproductvariation
)'

	DECLARE @CheckSql BIT

	SELECT @SQLTemp = ''

	SET @CheckSql = 0

	/* lastik için filtre koşulları: 1: Lastik, 2: Jant, 3: Karpaleti */
	IF isnull(@ProductType, 0) <> 0
		SELECT @SQLSIMULASYON += ' And Product.ProductType=' + CAST(@ProductType AS NVARCHAR)

	IF @ProductPropModelID IS NOT NULL
		SELECT @SQLSIMULASYON += ' And ProductPropSizeRelation.ProductPropModelID=' + CAST(@ProductPropModelID AS NVARCHAR)

	IF @ProductPropBrandID IS NOT NULL
		SELECT @SQLSIMULASYON += ' And ProductPropSizeRelation.ProductPropBrandID=' + CAST(@ProductPropBrandID AS NVARCHAR)

	IF @ProductPropYearID IS NOT NULL
		SELECT @SQLSIMULASYON += ' And ProductPropSizeRelation.ProductPropYearID=' + CAST(@ProductPropYearID AS NVARCHAR)

	IF @ProductPropMotorID IS NOT NULL
		SELECT @SQLSIMULASYON += ' And ProductPropSizeRelation.ProductPropMotorID=' + CAST(@ProductPropMotorID AS NVARCHAR)

	IF @VehicleType IS NOT NULL
		SELECT @SQLSIMULASYON += ' And Product.VehicleTypeID=' + CAST(@VehicleType AS NVARCHAR)

	/* [SQLi] Sezon listesi metne eklenmiyor; parametre STRING_SPLIT ile açılıyor.
	   Eski kodla uyum için değerlerdeki tırnaklar temizlenir ('Yaz','Kış' ya da 1,2 gibi her iki biçim de çalışır). */
	IF isnull(@Season, '') <> ''
		SELECT @SQLSIMULASYON += ' And (Product.Season) in (SELECT LTRIM(RTRIM(REPLACE(value, '''''''', ''''))) FROM STRING_SPLIT(@p_Season, '','')) '

	IF ISNULL(@SortExpression, '') <> ''
		IF CHARINDEX('ProductionDate', @SortExpression) > 0
			SELECT @SQLSIMULASYON += ' AND ISNULL(Replace(Product.ProductionDate,'' '',''''),'''') <> '''' ';

	IF nullif(@TireFilter, 0) IS NOT NULL
	BEGIN
		SET @TireFilter = iif(@TireFilter & 3 = 3, @TireFilter - 3, @TireFilter) /*sıfır ve ikinci el seçerse ikisi de gelsin */

		SELECT @SQLSIMULASYON += ' AND (isnull(Product.TireFilter,1)&' + Cast(@TireFilter AS NVARCHAR(26)) + ')=' + Cast(@TireFilter AS NVARCHAR(26))
	END

	IF nullif(@MainProducts, 0) > 0
		SELECT @SQLSIMULASYON += ' and  Isnull(Product.MainProducts,0)&' + CAST(@MainProducts AS NVARCHAR(26)) + '>0'

	/* lastik veya jant ebatlarına göre arama */
	IF (
			@ProductType != 3
			AND @ProductType IS NOT NULL
			)
	BEGIN
		IF @WidthID IS NOT NULL
			SELECT @SQLTemp += ' And Product.WidthID=' + CAST(@WidthID AS NVARCHAR)

		IF @HeightID IS NOT NULL
			SELECT @SQLTemp += ' And Product.HeightID=' + CAST(@HeightID AS NVARCHAR)

		/* jant ebat aramada null gelmeli */
		IF @DiaID IS NOT NULL
			SELECT @SQLTemp += ' And Product.DiaID=' + CAST(@DiaID AS NVARCHAR)
	END

	/* kar paleti arama */
	IF (@ProductType = 3)
	BEGIN
		IF @WidthID IS NOT NULL
			SELECT @SQLTemp += ' And ProductTireSize.WidthID=' + CAST(@WidthID AS NVARCHAR)

		IF @HeightID IS NOT NULL
			SELECT @SQLTemp += ' And ProductTireSize.HeightID=' + CAST(@HeightID AS NVARCHAR)

		IF @DiaID IS NOT NULL
			SELECT @SQLTemp += ' And ProductTireSize.DiaID=' + CAST(@DiaID AS NVARCHAR)
	END

	IF @SQLTemp <> ''
		SELECT @SQLSIMULASYON += @SQLTemp

	/* [SQLi] Arama kutusundan gelen kodlar parametre olarak LIKE'a gider */
	IF @OEMCode <> ''
		SELECT @SQLSIMULASYON += ' And [Product].OEM LIKE N''%'' + @p_OEMCode + N''%'''

	IF @ManufacturerPartNumber <> ''
		SELECT @SQLSIMULASYON += ' And [Product].ManufacturerPartNumber LIKE N''%'' + @p_ManufacturerPartNumber + N''%'''

	IF @ProductCode <> ''
		SELECT @SQLSIMULASYON += ' And [Product].ProductCode LIKE N''%'' + @p_ProductCode + N''%'''

	IF (@CategoryID <> 0)
		SELECT @SQLSIMULASYON += ' And (Category.CategoryPath LIKE ''%,' + CAST(@CategoryID AS NVARCHAR) + ',%'' OR ' + CAST(@CategoryID AS NVARCHAR) + '=0) '

	BEGIN /* Sorgu Tipine Filtereler Ayarlanıyor */
		IF (@ProductSQLType = 3)
			PRINT 'İşlem Yapılmadı'

		IF (@ProductSQLType = 4)
		BEGIN
			IF @ProductSearchType = 2
				SELECT @SQLSIMULASYON += '  And Product.MainProducts&power(2,7)=power(2,7) '
			ELSE IF @ProductSearchType = 1
				SELECT @SQLSIMULASYON += '  And Product.MainProducts&power(2,9)=power(2,9) '

			IF (@MinPrice > 0)
				AND (@MaxPrice > 0)
				SELECT @SQLSIMULASYON += ' And (price*Exchangeprice BETWEEN ' + CAST(@MinPrice AS NVARCHAR) + ' And ' + CAST(@MaxPrice AS NVARCHAR) + ') '
			ELSE
			BEGIN
				IF @MinPrice > 0
					SELECT @SQLSIMULASYON += ' And (case 
											WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') And ISNULL(Price.PriceEndDate, ''01.01.2033'') THEN
											CAST(ISNULL(IIF(ISNULL(Price.PriceValue,0)=0,Price.Price,Price.PriceValue),0) *1.00 AS DECIMAL(18,2))  
											ELSE  CAST(ISNULL(Price.Price,0)*1.00  AS DECIMAL(18,2))  
											end*Currency.saleprice>=' + CAST(@MinPrice AS NVARCHAR) + ') '

				IF @MaxPrice > 0
					SELECT @SQLSIMULASYON += ' And (case 
											WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') And ISNULL(Price.PriceEndDate, ''01.01.2033'') THEN
											CAST(ISNULL(IIF(ISNULL(Price.PriceValue,0)=0,Price.Price,Price.PriceValue),0) *1.00 AS DECIMAL(18,2))  
											ELSE  CAST(ISNULL(Price.Price,0)*1.00  AS DECIMAL(18,2))  
											end*Currency.saleprice<=' + CAST(@MaxPrice AS NVARCHAR) + ') '
			END
		END
	END

	IF (
			@MinStockFilter <> '0'
			AND @MinStockFilter <> ''
			)
		AND @PlatformID = 1
		/* Depo gizleme */
		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
			SELECT @SQLSIMULASYON += '	And 	 CAST(ISNULL(tblDepot.StockNumber,0) AS DECIMAL(18,2)) >=' + CAST(@MinStockFilter AS NVARCHAR)
		ELSE
			SELECT @SQLSIMULASYON += '	And 	 CAST(ISNULL(Product.StockNumber,0) AS DECIMAL(18,2)) >=' + CAST(@MinStockFilter AS NVARCHAR)

	/* [SQLi] */
	IF (ISNULL(@ProductShortCode, '') <> '')
		SELECT @SQLSIMULASYON += '	And (Product.ProductShortCode LIKE N''%'' + @p_ProductShortCode + N''%'' )'

	IF @Trantype <> 25
		IF ISNULL(@BrandID, 0) <> 0
			SELECT @SQLSIMULASYON += ' And Product.BrandID=' + CAST(@BrandID AS NVARCHAR)
		ELSE IF (@BrandIDValues <> '')
			SELECT @SQLSIMULASYON += ' And Product.BrandID in (' + CAST(@BrandIDValues AS NVARCHAR) + ')'

	/* 1. Firmaya özel fiyat varsa genel fiyatı sil */
	IF isnull(@CompanyID, 0) <> 0
	BEGIN
		SELECT @SQLSIMULASYON += '
DELETE P
FROM #PROVA P
WHERE P.CompanyID = 0
  AND EXISTS (
      SELECT 1
      FROM #PROVA P2
      WHERE P2.ProductID = P.ProductID
        AND P2.CompanyID > 0
  );
			'
	END
	ELSE IF @DBName = 'b2bsaygili'
	BEGIN
		SELECT @SQLSIMULASYON += '
			DELETE #PROVA
			FROM #PROVA
			LEFT OUTER JOIN
			(
			SELECT MAX(ProductDiscountID2) AS RowId,ProductID
			FROM #PROVA
			GROUP BY ProductID
			) AS KeepRows ON #PROVA.ProductDiscountID2 = KeepRows.RowId
			AND #PROVA.ProductID = KeepRows.ProductID
			WHERE KeepRows.RowId IS NULL;
			'
	END

	/*
		Simülasyon Sorgunun Yapıldı Bölüm Bitişi
	*/
	/* TRANTYPE 27 - ADEDE GÖRE FİYAT LİSTESİ (#PROVA'dan iskontolu fiyatlar).
	   NOT: "from #PROVA as TblProva  ROW_NUMBER() OVER (...)" sözdizimi hatalı; bu TranType her zaman hata verir.
	   İşlev değişmesin diye düzeltilmedi. */
	IF @Trantype = 27
	BEGIN
		SELECT @SQLGERCEK = '
	select PriceID,ProductID,MinQuantity,MaxQuantity,CurrencyToken, CAST(ISNULL(TblProva.ActualPrice, ISNULL(TblProva.Price, 0)) * 1.000 AS decimal(18, 2)) AS ActualPrice,  CAST(TblProva.Price * (1 - TblProva.Discount1 / 100) * (1 - TblProva.Discount2 / 100) * (1 - TblProva.Discount3 / 100) * (1 - TblProva.Discount4 / 100) * (1 - TblProva.Discount5 / 100) * (1 - TblProva.Discount6 / 100) * (1 - TblProva.Discount7 / 100) * (1 - TblProva.Discount8 / 100) * (1 - TblProva.Discount9 / 100) * (1 - TblProva.Discount10 / 100) * (1 - TblProva.Discount11 / 100) * (1 - TblProva.Discount12 / 100) * (1 - TblProva.Discount13 / 100) * (1 - TblProva.Discount14 / 100) AS decimal(18, 2)) AS Price,PriceCode, '

		SELECT @SQLGERCEK += 'TblProva.Discount1,TblProva.Discount2,TblProva.Discount3,TblProva.Discount4,TblProva.Discount5,TblProva.Discount6,TblProva.Discount7,TblProva.Discount8,TblProva.Discount9,TblProva.Discount10,TblProva.Discount11,TblProva.Discount12,TblProva.Discount13 ,TblProva.Discount14 '

		SELECT @SQLGERCEK += ' from #PROVA as TblProva '

		SELECT @SQLGERCEK += ' 		ROW_NUMBER() OVER (ORDER BY isnull(price,0) desc) 
 '

		/* [SQLi] exec() yerine parametreli sp_executesql */
		SET @SQLExec = CAST(@SQLGIRISDEGISKENLER AS NVARCHAR(MAX)) + @SQLTMPTABLEKONTROL + @SQLSIMULASYON + @SQLGERCEK + @SQLTMPTABLEKONTROL
		EXEC sp_executesql @SQLExec, @ExecParamDef
			,@p_PriceCode = @PriceCode, @p_SupplierName = @pv_SupplierName, @p_Season = @pv_Season
			,@p_OEMCode = @pv_OEMCode, @p_ManufacturerPartNumber = @pv_ManufacturerPartNumber
			,@p_ProductCode = @pv_ProductCode, @p_ProductShortCode = @pv_ProductShortCode

		RETURN
	END

	SET @SQLSIMULASYON += '	
			SET @CountProductIDs = 
			( select Count(*) from #PROVA as TblProva  where 1=1 
	'

	/*İsmail eğer hiç filtre seçilmezse 0 gönderiyor. */
	IF @FilterKeyIDs = 0
		SET @FilterKeyIDs = 1

	/*V1 Filter - Kormetal */
	IF (@FilterValueIDS <> '')
		SELECT @SQLSIMULASYON += ' And TblProva.ProductID in (SELECT ProductID FROM ProductFilter (nolock) where  ProductFilter.FilterValueID in (' + @FilterValueIDS + ')
		GROUP BY ProductID
		HAVING COUNT(*) = ' + Cast(@FilterKeyIDS AS NVARCHAR) + ') '

	SELECT @SQLSIMULASYON += ')  '

	SELECT @SQLGERCEK = ''

	IF @Trantype <> 501
	BEGIN
		SELECT @SQLGERCEK = ''

		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36)
		BEGIN
			SELECT @SQLGERCEK += 
				'
SELECT *
FROM (
	SELECT DISTINCT PaymentRecordID
		,Total
		,PriceID
		,CriticStockNumber
		,StockNumberComing
		,ExchangePrice
		,CurrencyToken
		,RetailPriceCurrencyToken
		,CurrencyID
		,CurrencyTokenChanged
		,CurrencyTokenNormal
		,ImageUrl
		,ProductID
		,VariationID
		,BrandID
		,CreditCardText
		,TransferText
		,TaxRatio
		,StockNumber
		,UseMultiPrice
		,MAX((
				SELECT Price
				WHERE PaymentRecordID = 1
				)) OVER (PARTITION BY PRODUCTID) Price
		,PriceWithOrWithoutTax
		,RetailPriceWithOrWithoutTax
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 3
				)) OVER (PARTITION BY PRODUCTID), 0) CreditPrice
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 2
				)) OVER (PARTITION BY PRODUCTID), 0) TransferPrice
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 6
				)) OVER (PARTITION BY PRODUCTID), 0) CreditTaxPrice
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 4
				)) OVER (PARTITION BY PRODUCTID), 0) CreditLaterPrice
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 7
				)) OVER (PARTITION BY PRODUCTID), 0) CreditLaterPrice2		
		,ISNULL(MAX((
				SELECT CreditPrice
				WHERE PaymentRecordID = 1
				)) OVER (PARTITION BY PRODUCTID), 0) CurrentAccountPrice
		,ISNULL(MAX((
				SELECT CreditPriceWithOrWithoutTax
				WHERE PaymentRecordID = 2
				)) OVER (PARTITION BY PRODUCTID), 0) TransferPriceWithOrWithoutTax
		,ISNULL(MAX((
				SELECT CreditPriceWithOrWithoutTax
				WHERE PaymentRecordID = 4
				)) OVER (PARTITION BY PRODUCTID), 0) CreditLaterPriceWithOrWithoutTax
		,PriceNormal
		,MinQuantity
		,PurchasePrice
		,ActualPrice
		,RetailPrice
		,Discount1
		,Discount2
		,Discount3
		,Discount4
		,Discount5
		,Discount6
		,Discount7
		,Discount8
		,Discount9
		,Discount10
		,Discount11
		,Discount12
		,Discount13
		,Discount14
		,IsPromotion '

			IF @Trantype = 500
				SELECT @SQLGERCEK += '
			,SETitle,
			ProductName,
			PackageQuantity,
			CategoryID,
			SEDescription,
			SEKeyword,
			ProductHeight,
			ProductWidth,
			ProductDepth,
			ProductVolume,
			ProductionDate,
			VideoEmbed,
			ExplodedView,
			VehicleTypeID,
			FixedPriceByVariation,
			rotate360,
			flipper,
			Purchasable,
			0 as 	retailPricewithourtax,
			0 as PriceWithoutTax,
			0 as actualPriceWithTax,
			0 as RetailPriceWithoutTax,
			ProductDescription,
			ProductShortDescription 
			'

			SELECT @SQLGERCEK += '	FROM (
'
		END

		SELECT @SQLGERCEK += '

		SELECT
		isnull(PaymentRecordID,1) as PaymentRecordID,
		@CountProductIDs as Total,
		TblProva.PriceID,
		CAST(isnull(Product.CriticStockNumber,'''') AS INT) as CriticStockNumber,
		'

		IF @trantype <> 500
			SELECT @sqlgercek += '		isnull(Product.StockNumberComing,0) as StockNumberComing,
		Product.VariationID, '

		IF (@ProductSQLType = 3)
			SELECT @SQLGERCEK += ' 0 as ExchangePrice,'''' as CurrencyToken,'''' as RetailPriceCurrencyToken,0 as CurrencyID,'''' as CurrencyTokenChanged,'''' as  CurrencyTokenNormal, '
		ELSE
			SELECT @SQLGERCEK += ' TblProva.ExchangePrice,TblProva.CurrencyToken, tblProva.RetailPriceCurrencyToken,TblProva.CurrencyID,TblProva.CurrencyTokenChanged, TblProva.CurrencyTokenNormal,'

		SELECT @SQLGERCEK += '
		Product.ImageUrl,
		Product.ProductID,
		Product.BrandID, 
		Brand.CreditCardText, 
		Brand.TransferText,
		CAST(ISNULL(NULLIF(Product.PackageUnit, 0), 1) AS DECIMAL(18,6)) AS PackageUnit,
		'

		IF @NoTax = 1
			SELECT @SQLGERCEK += '0 as TaxRatio , '
		ELSE
			SELECT @SQLGERCEK += 'Product.TaxRatio , '

		if @DBName = 'b2bsafirnalburiye'
		begin
			IF (@ProductSQLType = 3)
				SELECT @SQLGERCEK += '
		ISNULL(s.StockNumber,0) as RealStockNumber,
		ISNULL(s.StockNumberBuffer,0)  as ReservedStockNumber,
		isnull(TblProva.StockNumber, 0) AS StockNumber, '
			ELSE
			BEGIN
				IF @Mainpage = 1
					SELECT @SQLGERCEK += '
		ISNULL(s.StockNumber,0) as RealStockNumber,
		ISNULL(s.StockNumberBuffer,0)  as ReservedStockNumber,
		isnull(Product.StockNumber,0)   AS StockNumber, '
				ELSE
					SELECT @SQLGERCEK += '
		ISNULL(s.StockNumber,0) as RealStockNumber,
		ISNULL(s.StockNumberBuffer,0)  as ReservedStockNumber,
		isnull(TblProva.StockNumber, 0) AS StockNumber, '
			END
		end
		else
		begin
			IF (@ProductSQLType = 3)
				SELECT @SQLGERCEK += ' isnull(TblProva.StockNumber,0) as StockNumber,'
			ELSE
			BEGIN
				IF @Mainpage = 1
					SELECT @SQLGERCEK += 'isnull(Product.StockNumber,0)  as StockNumber, '
				ELSE
					SELECT @SQLGERCEK += 'isnull(TblProva.StockNumber,0) as StockNumber,  '
			END
		end

		BEGIN
			SELECT @SQLGERCEK += '
		ISNULL(TblProva.MultiPrice,0) as UseMultiPrice, '

			IF @ProductSQLType = 3
			BEGIN
				SELECT @SQLGERCEK += '0 AS Price,'
				SELECT @SQLGERCEK += '0 AS PriceWithOrWithoutTax,'
			END
			ELSE
			BEGIN
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as Price,'

				SELECT @SQLGERCEK += ' 	CAST(TblProva.PriceWithOrWithoutTax * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PriceWithOrWithoutTax,'
			END

			/*RetailPriceWithOrWithoutTax BEGIN*/
			SELECT @SQLGERCEK += ' CAST((ISNULL(TblProva.RetailPrice,0)'

			IF @TaxInRatio = 0
				OR @TaxInRatio = 3
				SELECT @SQLGERCEK += '*(Product.TaxRatio+100)/100 '

			SELECT @SQLGERCEK += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPriceWithOrWithoutTax,'
			/*RetailPriceWithOrWithoutTax END*/

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditPrice,'
			ELSE IF (@DiscountOption = 5) /* mukuca için yapıldı */
				SELECT @SQLGERCEK += 'iif(isnull(Brand.Ratio,0)<>0,
		CAST(TblProva.Price  *  ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CreditPrice,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditPrice,'

			/*CreditPriceWithOrWithoutTax - ParameterAdmin bit 36 dış sorgusu için yardımcı kolon*/
			IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36)
			BEGIN
				IF @ProductSQLType = 3
					SELECT @SQLGERCEK += '0 AS CreditPriceWithOrWithoutTax,'
				ELSE IF (@DiscountOption = 5)
					SELECT @SQLGERCEK += 'iif(isnull(Brand.Ratio,0)<>0,
		CAST(TblProva.PriceWithOrWithoutTax * ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),
		CAST(TblProva.PriceWithOrWithoutTax' + @DiscChain + '* ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CreditPriceWithOrWithoutTax,'
				ELSE
					SELECT @SQLGERCEK += ' CAST(TblProva.PriceWithOrWithoutTax' + @DiscChain + '* ((isnull(Brand.Ratio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditPriceWithOrWithoutTax,'
			END

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditPrice,0 AS TransferPrice,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(Brand.TransferRatio,0)<>0,
		CAST(TblProva.Price  *  ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as TransferPrice,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as TransferPrice,'

			/*TransferPriceWithOrWithoutTax*/
			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS TransferPriceWithOrWithoutTax,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(Brand.TransferRatio,0)<>0,
		CAST(TblProva.PriceWithOrWithoutTax * ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')),
		CAST(TblProva.PriceWithOrWithoutTax' + @DiscChain + '* ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as TransferPriceWithOrWithoutTax,'
			ELSE
				SELECT @SQLGERCEK += ' CAST(TblProva.PriceWithOrWithoutTax' + @DiscChain + '* ((isnull(Brand.TransferRatio,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as TransferPriceWithOrWithoutTax,'

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditTaxPrice,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(/*Brand.TransferRatio*/null,0)<>0,
		CAST(TblProva.Price  *  ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CreditTaxPrice,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditTaxPrice,'

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditLaterPrice,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(/*Brand.TransferRatio*/null,0)<>0,
		CAST(TblProva.Price  *  ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CreditLaterPrice,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditLaterPrice,'

			/*CreditLaterPriceWithOrWithoutTax*/
			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditLaterPriceWithOrWithoutTax,'
			ELSE
				SELECT @SQLGERCEK += ' CAST(TblProva.PriceWithOrWithoutTax' + @DiscChain + ' AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditLaterPriceWithOrWithoutTax,'

			/*ferit ekledi*/
			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CreditLaterPrice2,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(/*Brand.TransferRatio*/null,0)<>0,
		CAST(TblProva.Price  *  ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CreditLaterPrice2,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CreditLaterPrice2,'

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS CurrentAccountPrice,'
			ELSE IF (@DiscountOption = 5)
				SELECT @SQLGERCEK += 'iif(isnull(/*Brand.TransferRatio*/null,0)<>0,
		CAST(TblProva.Price  *  ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))
		, 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) as CurrentAccountPrice,'
			ELSE
				SELECT @SQLGERCEK += ' 	CAST(TblProva.Price  * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100) * ((isnull(/*Brand.TransferRatio*/null,0)+100)/100) AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as CurrentAccountPrice,'

			/*PriceNormal BEGIN*/
			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += '0 AS PriceNormal,0 AS TransferPrice, 0 as MinQuantity,'
			ELSE
			BEGIN
				IF @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 27) = power(CONVERT(BIGINT, 2), 27) /* ferit decovita için */
					SELECT @SQLGERCEK += 'CAST( ISNULL(TblProva.ActualPrice,0)*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))
				ELSE
					SELECT @SQLGERCEK += 'CAST( ISNULL(TblProva.Price,0)*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))

				SELECT @SQLGERCEK += '  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))  AS PriceNormal,isnull(TblProva.Minquantity,0) as MinQuantity, '
			END

			IF @DBName = 'b2bsaygili'
				SELECT @SQLGERCEK += '	cast(TblProva.ActualPrice AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PurchasePrice,'
			ELSE
			BEGIN
				IF @ProductSQLType = 3
					SELECT @SQLGERCEK += '0 AS PurchasePrice,'
				ELSE
					SELECT @SQLGERCEK += '	cast(TblProva.PurchasePrice AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PurchasePrice,'
			END

			IF @ProductSQLType = 3
				SELECT @SQLGERCEK += ' 0 AS ActualPrice,'
			ELSE
			BEGIN
				/*ActualPrice BEGIN*/
				SELECT @SQLGERCEK += 'CAST( ISNULL(TblProva.ActualPrice,0)*' + CAST(@CustomerIncreaseRate AS NVARCHAR(10))

				IF @TaxInRatio = 1
					OR @TaxInRatio = 2
					SELECT @SQLGERCEK += '*(Product.TaxRatio+100)/100 '

				SELECT @SQLGERCEK += '  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))  AS ActualPrice, '
			END

			IF @DBName = 'b2bsaygili'
				SELECT @SQLGERCEK += ' 	CAST(TblProva.ActualPrice * ( 1- TblProva.SDiscount1/100)* ( 1- TblProva.SDiscount2/100)* ( 1- TblProva.SDiscount3/100)* ( 1- TblProva.SDiscount4/100)* ( 1- TblProva.SDiscount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPrice,'
			ELSE
			BEGIN
				SELECT @SQLGERCEK += ' CAST((ISNULL(TblProva.RetailPrice,0)'

				IF @TaxInRatio = 1
					SELECT @SQLGERCEK += '*(Product.TaxRatio+100)/100 '

				SELECT @SQLGERCEK += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPrice, '
			END
		END

		IF @Trantype <> 25
		BEGIN
			SELECT @SQLGERCEK += '
		Product.CustomSortNo,
		Product.ProductType,
		Product.FilterID,
		Product.CountryCode as CountryShortCode,
		ISNULL(Product.VariationDesignType,-1) as VariationDesignType,
		Product.VariationKeyCount,Product.Hasstock,
		'

			SELECT @SQLGERCEK += '
		Product.ViewCount,
		  '

			/* Markaları Gösterme */
			IF @ParameterCustomerGroup = 1
				SELECT @SQLGERCEK += ' Null as BrandName,Null as FriendlyName,'
			ELSE
			BEGIN
				IF @ProductPropModelID IS NOT NULL
					OR @ProductPropBrandID IS NOT NULL
					OR @ProductPropYearID IS NOT NULL
					SELECT @SQLGERCEK += ' TblProva.PropBrandName as BrandName,''/''+BrandLanguage.FriendlyName as FriendlyName, ';

				SELECT @SQLGERCEK += ' BrandLanguage.BrandName,''/''+BrandLanguage.FriendlyName as FriendlyName,'
			END

			SELECT @SQLGERCEK += '
		  UseRelated,
		  Brand.Logo AS BrandLogoUrl,
		  Product.ProductCode,
		  isnull(Product.FixedPurchaseCount,1) as FixedPurchaseCount  ,
		  Product.ManufacturerPartNumber,
		  Product.OEM,
		  Product.FreeShipping,
		  Product.ImageCode,
		  Product.StockNumberComing,
		  Product.StockNumberComingDeliveryNote,
		  Product.Consumption,
		  Product.Lubricity,
		  Product.NoiseLevel,
		  Product.StockTypeID,
		  '

			IF @Trantype = 500
				SELECT @SQLGERCEK += '
			ProductLanguage.SETitle,
			ProductLanguage.SEDescription,
			ProductLanguage.SEKeywords AS SEKeyword,
			ProductHeight,
			ProductWidth,
			ProductDepth,
			ProductVolume,
			ProductionDate,
			ProductLanguage.VideoEmbed,
			ProductLanguage.ExplodedView,
			Product.VehicleTypeID,
			Product.FixedPriceByVariation,
			Product.rotate360,
			Product.flipper,
			Product.Purchasable,
			0 as 	retailPricewithourtax,
			0 as PriceWithoutTax,
			0 as actualPriceWithTax,
			0 as RetailPriceWithoutTax,
			ProductLanguage.ProductDescription,
			ProductLanguage.ProductShortDescription, 
			'
			ELSE
				SELECT @SQLGERCEK += ' 
			ProductLanguage.ProductShortDescription,
			NULL AS ProductDescription, 
			NULL as ExplodedView,
			NULL as VehicleTypeID, 
			Null as VideoEmbed,
			NULL as ProductWeight, 
			Null as ProductVolume, 
			Null as VideoEmbed,
			NULL as ProductWeight, 
			Null as ProductVolume, 
			'

			SELECT @SQLGERCEK += '
			StockTypeLanguage.Name as StockType,
			Product.ProductWeight,
			Product.PalletQuantity,
			Product.[Length] AS ProductLength, '

			SELECT @SQLGERCEK += '
					IIF(left(ProductLanguage.FriendlyName,1)=''/'',ProductLanguage.FriendlyName,''/''+ProductLanguage.FriendlyName) as FriendlyUrl,'

			SELECT @SQLGERCEK += '
			Product.NewSortNo,
			Product.ProductWidth as Width,
			Product.ProductHeight as Height,
			Product.ProductDepth as Depth,
			Brand.SortNo  as BrandSortNo,
			ISNULL(Product.Mainpage,0) as Mainpage,
			ISNULL(Product.MainpageSortNo,0) as MainpageSortNo,'

			IF @trantype <> 500
				SELECT @SQLGERCEK += 'Replace(Product.ProductionDate,'' '','''') as ProductionDate,'

			SELECT @SQLGERCEK += ' Product.Shipment,
			Product.GetProposal, '

			IF @ProductPropModelID IS NOT NULL
				OR @ProductPropBrandID IS NOT NULL
				OR @ProductPropYearID IS NOT NULL
				SELECT @SQLGERCEK += 'TblProva.PropModelName as ProductShortCode, ';
			ELSE
				SELECT @SQLGERCEK += 'Product.ProductShortCode, '

			IF (@ParameterOrder & power(CONVERT(BIGINT, 2), 39) = power(CONVERT(BIGINT, 2), 39))
				SELECT @SQLGERCEK += ' 1 as PackageQuantity, '
			ELSE
				SELECT @SQLGERCEK += 'Product.PackageQuantity, '

			SELECT @SQLGERCEK += '		Product.VariationID,
			ProductLanguage.ProductName,
			ISNULL(Product.TotalRank,0) as TotalRank,
			isnull(Product.CommentCount,0) as CommentCount,
			Product.CreateDate, '

			IF @TRANTYPE <> 500
				SELECT @SQLGERCEK += ' Product.FixedPriceByVariation, Product.Purchasable,'

			SELECT @SQLGERCEK += ' ISnull(MainProducts,0) as MainProducts,
			Product.Icon1,
			Product.Icon2,
			Product.Icon3,
			Product.Icon4,
			Product.Icon5,
			Product.Icon6,
			Product.Icon7,
			Product.Icon8,
			Product.Season ,
			0 as ColorCode,
			Product.Field1,
			Product.Field2,
			Product.Field3,
			Product.Field4,
			Product.Field5,
			Product.Field6,
			Null as Expiry,
			PackageLanguage.PackageName,
		  '

			BEGIN /* AlanListesi Belirleniyor */
				IF (@ProductSQLType = 3)
				BEGIN
					SELECT @SQLGERCEK += ' Null as PriceNormal,'
					SELECT @SQLGERCEK += ' Null as PurchasePrice,'
					SELECT @SQLGERCEK += ' TblProva.ActualPrice,'
					SELECT @SQLGERCEK += ' TblProva.Price,'
					SELECT @SQLGERCEK += ' 0 as CreditPrice,'
					SELECT @SQLGERCEK += ' 0 as TransferPrice,'
					SELECT @SQLGERCEK += ' 0 as CreditTaxPrice,'
					SELECT @SQLGERCEK += ' 0 as CreditLaterPrice,'
					SELECT @SQLGERCEK += ' 0 as CreditLaterPrice2,'
					SELECT @SQLGERCEK += ' 0 as CurrentAccountPrice,'
					SELECT @SQLGERCEK += ' TblProva.RetailPrice,'
					SELECT @SQLGERCEK += ' Null AS CurrencyTokenNormal
												  ,Null as PackageName 
												  ,0 as PriceWithOrWithoutTax
												  ,0 as CreditPrice
												  ,0 as UseMultiPrice
												  ,0 as RetailPriceWithOrWithoutTax,
												  '
				END
			END

			SELECT @SQLGERCEK += ' NULL as CategoryPath ,'

			IF @Trantype = 500
				SELECT @SQLGERCEK += ' isnull(TblProva.CategoryID,0) as CategoryID, '
		END /* Trantype<>25 */

		SELECT @SQLGERCEK += '
		TblProva.Discount1,
		TblProva.Discount2,
		TblProva.Discount3,
		TblProva.Discount4,
		TblProva.Discount5,
		TblProva.Discount6,
		TblProva.Discount7,
		TblProva.Discount8,
		TblProva.Discount9,
		TblProva.Discount10,
		TblProva.Discount11,
		TblProva.Discount12,
		TblProva.Discount13,
		TblProva.Discount14,'

		IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
			SELECT @SQLGERCEK += 'Isnull(PromotionDetail.IsPromotion,0) IsPromotion 
			from Product (nolock)  LEFT JOIN (SELECT DISTINCT
				ProductID,
				1 AS IsPromotion
			FROM
				PromotionDetail (nolock)
				inner join promotions (nolock) on promotions.promotionID=PromotionDetail.promotionID
			where
				promotiontypeID<>5 and promotions.active = 1) PromotionDetail ON Product.ProductID=PromotionDetail.ProductID '
		ELSE
			SELECT @SQLGERCEK += '0 as IsPromotion	from Product (nolock) '

		IF @Trantype = 25
			SELECT @SQLGERCEK += ' 	Inner Join   #PROVA  as TblProva   '
		ELSE
		BEGIN
			SELECT @SQLGERCEK += ' Inner Join ( select * from #PROVA as TblProva  where 1=1 	'

			IF @FilterKeyIDs = 0
				SET @FilterKeyIDs = 1

			IF (@FilterValueIDS <> '')
				SELECT @SQLGERCEK += ' And TblProva.ProductID in (SELECT ProductID FROM ProductFilter (nolock) where  ProductFilter.FilterValueID in (' + @FilterValueIDS + ')
		GROUP BY ProductID
		HAVING COUNT(*) = ' + Cast(@FilterKeyIDS AS NVARCHAR) + ') '

			SELECT @SQLGERCEK += ')  as TblProva   '
		END

		SELECT @SQLGERCEK += ' on TblProva.ProductID = Product.ProductID LEFT JOIN  Brand ON Product.BrandID = Brand.BrandID '

		IF @DBName = 'b2bsafirnalburiye'
			SELECT @SQLGERCEK += '         left join stock s on s.ProductID = TblProva.ProductID   '

		IF @carttime = 1
			SELECT @SQLGERCEK += '  Left join (select CartDetail.Quantity as CartQuantity,ProductID from CartDetail (nolock) where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()
	) as tbl on Product.ProductID = tbl.ProductID '

		IF @Trantype <> 25
		BEGIN
			SELECT @SQLGERCEK += ' INNER JOIN ProductLanguage (nolock) ON Product.ProductID = ProductLanguage.ProductID '

			SELECT @SQLGERCEK += ' INNER JOIN  StockTypeLanguage (nolock) ON  StockTypeLanguage.StockTypeID=Product.StockTypeID and StockTypeLanguage.LanguageCode=''' + @LanguageCode + ''' 
	LEFT JOIN  PackageLanguage (nolock) ON  PackageLanguage.PackageID=Product.PackageID and PackageLanguage.LanguageCode=''' + @LanguageCode + ''''

			/* [SQLi] */
			IF (isnull(@SupplierName, '') <> '')
				SELECT @SQLGERCEK += ' INNER JOIN ProductSupplier (nolock) ON  ProductSupplier.ProductID = Product.ProductID  
	INNER JOIN Supplier ON Supplier.SupplierID = ProductSupplier.SupplierID       and Supplier.SupplierName = @p_SupplierName '

			IF ISNULL(@SeoTagID, 0) <> 0
				SELECT @SQLGERCEK += ' INNER JOIN ProductSeoTag (nolock) ON Product.ProductID = ProductSeoTag.ProductID and  ProductSeoTag.SeoTagID= ' + CAST(@SeoTagID AS NVARCHAR(1000))

			IF (@ProductType = 3)
				SELECT @SQLGERCEK += ' INNER JOIN ProductTireSize (nolock) ON Product.ProductID=ProductTireSize.ProductID ';

			/* [SQLi] @FilterValue yukarıda kara liste kontrolünden geçti */
			IF (isnull(@FilterValue, '') <> '')
				SELECT @SQLGERCEK += ' ' + @FilterValue + ' '

			SELECT @SQLGERCEK += ' LEFT JOIN  BrandLanguage (nolock) ON BrandLanguage.BrandID = Product.BrandID and BrandLanguage.LanguageCode=''' + @LanguageCode + ''''

			SELECT @SQLGERCEK += '	 WHERE  ProductLanguage.LanguageCode=''' + @LanguageCode + ''''

			/*Ürün detayda varyasyon fiyatı gelmesi için Price.Main=1 olan kaydı getiriyoruz.*/
			IF @Trantype = 500
				AND @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 5) = power(CONVERT(BIGINT, 2), 5)
				SELECT @SQLGERCEK += ' and TblProva.Main=1 '
		END
	END

	IF @Trantype <> 500
		AND @Trantype <> 501
	BEGIN
		IF @Mainpage = 1
			SET @RowEndIndex = '200'

		IF @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 19) = power(CONVERT(BIGINT, 2), 19)
			SET @RowEndIndex = 200
		ELSE
			SET @RowEndIndex = 25

		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36)
			SELECT @SQLGERCEK += ' 		) A
	) AA
WHERE PAYMENTRECORDID = 1 '

		IF @DBName = 'b2bsgs'
			set @SortExpression = 'NewSortNo,ProductID '

		IF ISNULL(@ProductID, '') <> ''
			AND CHARINDEX('Productsortno', @SortExpression) > 0 /* varsayılan Productsortno */
			SELECT @SQLGERCEK += ' Order by RowNumber '
		ELSE
			/* [SQLi] @SortExpression yukarıda yalnızca kolon adı karakterleriyle sınırlandı */
			SELECT @SQLGERCEK += ' Order by ' + CAST(@SortExpression AS NVARCHAR(Max)) + ' ;'
	END
END


SET @SQL1a = ''
SET @SQL2a = ''
SET @SQL3a = ''
SET @SQL4 = ''
SET @SQL4a = ''
SET @SQL7 = ''
SET @SQL5 = ''
SET @SQL6 = ''

/* DEPO STOK LİSTESİ (liste/detay sonuçlarının yanında): @ParameterStock bit 1 ile depoların stokları döner.
   NOT: @FilterValueIDS doluysa bu sorguya "TempTbl.ProductID" ekleniyor ama sorguda TempTbl yok; hata verir. Davranış korunmuştur. */
IF (isnull(@MainProducts, 0) <> 1)
	AND (
		(
			ISNULL(@RelatedProductID, '') = ''
			AND (
				/* Depoları Göster */
				(@parameterStock & 1 = 1)
				)
			)
		)
BEGIN
	IF @ParameterStock & 1024 <> 1024
	BEGIN
		/* tables 9 depo */
		SELECT @SQL6 = '
					SELECT        Stock.ProductID,DepotLanguage.DepotName,	isnull(Stock.StockNumber,0)-isnull(Stock.StockNumberbuffer,0) as StockNumber,
					Depot.SortNo,depot.DepotID
					FROM  '

		/* Depo Gizle */
		SELECT @SQL6 += '  Stock (nolock) 	INNER JOIN
								 Depot (nolock) ON Stock.DepotID = Depot.DepotID And ISNULL(Depot.Active,1)=1  and isnull(Depot.ParameterDepot,0)&2!=2 
								 INNER JOIN DepotLanguage (nolock) on Depot.DepotID=DepotLanguage.DepotID and LanguageCode=''' + cast(@LanguageCode AS NVARCHAR(10)) + '''
								 '

		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
		BEGIN
			SELECT @SQL6 += '  left join CompanyBrand (nolock) on CompanyBrand.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
			SELECT @SQL6 += ' AND Stock.DepotID =( ISNULL(CompanyBrand.DepotID, 0)) '
		END

		IF @CartTime = 1
			SELECT @SQL6 += '
								 LEFT join (select CartDetail.Quantity as CartQuantity,ProductID from CartDetail (nolock) where CartDetail.CartTime=1 And CartDetail.ExpiryDate>GETDATE()
								   ) as tbl on Stock.ProductID = tbl.ProductID 
								   '

		SELECT @SQL6 += ' where  1=1 '

		IF ISNULL(@ProductID, '') <> ''
			SELECT @SQL6 += ' and  Stock.ProductID in (' + CAST(@ProductID AS NVARCHAR(max)) + ')'

		IF @parameterStock & 16 != 16
			AND (
				@MinStockFilter <> '0'
				AND @MinStockFilter <> ''
				)
			SELECT @SQL6 += ' and  ISNULL(Stock.StockNumber, 0) - ISNULL(Stock.StockNumberbuffer, 0)>=' + CAST(@MinStockFilter AS NVARCHAR) + ' '

		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
			SELECT @SQL6 += '	and  CompanyBrand.DepotID is null '

		IF (@ParameterAdmin & power(2, 10) = POWER(2, 10))
			and isnull(@UserAccountID, '') = ''
			SELECT @SQL6 += ' and ((select RegionID from Company (nolock) where CompanyID = ' + CAST(@CompanyID AS NVARCHAR) + ') in (SELECT CAST(value AS int) FROM STRING_SPLIT(Depot.RegionID, '',''))
				and isnull(Depot.ParameterDepot, 0)&16!=16
				'
	END
	ELSE
		SELECT @sql6 = ' ;select null;'

	/*İsmail eğer hiç filtre seçilmezse 0 gönderiyor. */
	IF @FilterKeyIDs = 0
		SET @FilterKeyIDs = 1

	IF (@FilterValueIDS <> '')
		SELECT @SQL6 += ' And TempTbl.ProductID in (SELECT ProductID FROM ProductFilter (nolock) where  ProductFilter.FilterValueID in (' + @FilterValueIDS + ')
				GROUP BY ProductID
				HAVING COUNT(*) = ' + Cast(@FilterKeyIDS AS NVARCHAR) + ')'

	IF @ParameterStock & 1024 <> 1024
		SELECT @SQL6 += ' order by SortNo '
END
ELSE
BEGIN
	SELECT @SQL6 = '
				select null where 1=0'
END

IF @SeoTagID <> 0
	SELECT @SQL6 += 'select SESeoDescription from SeoTagLanguage (nolock) where seotagID=' + CAST(@SeoTagID AS NVARCHAR(Max)) + ''

/* TRANTYPE 25 - KARŞILAŞTIRMA / JSON DIŞA AKTARIM: verilen @ProductID listesinin fiyat ve stokları;
   ayrıca araç modeli filtreleri, varyasyon resimleri (FromJson=0) veya varyasyon/kategori/resim listeleri (FromJson=1) döner. */
IF @Trantype = 25
	AND @FromJson != 1
	SELECT @SQL6 += 'SELECT  ProductFilter.ProductID,FilterKeyLanguage.Name as FilterKey,FilterValueLanguage.Name as FilterValue
						FROM ProductFilter (nolock)
						INNER JOIN FilterValue (nolock) ON ProductFilter.FilterValueID = FilterValue.FilterValueID
						INNER JOIN FilterKeyLanguage (nolock) ON FilterKeyLanguage.FilterKeyID = FilterValue.FilterKeyID
						INNER JOIN FilterValueLanguage (nolock) ON FilterValue.FilterValueID = FilterValueLanguage.FilterValueID  
						INNER JOIN ProductProp PP (NOLOCK) ON PP.Name = FilterValue.Parameter1
						WHERE ProductFilter.ProductID IN (' + CAST(@ProductID AS NVARCHAR(Max)) + ')
						and FilterValueLanguage.LanguageCode = ''' + @LanguageCode + '''
						and FilterKeyLanguage.LanguageCode=''' + @LanguageCode + '''
						AND pp.ProductPropType = 2
						order by ProductFilter.ProductID,FilterKeyLanguage.Name 
						'

IF @Trantype = 25
BEGIN
	IF @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 22) = power(CONVERT(BIGINT, 2), 22)
	BEGIN
		IF @DBName = 'b2btex' /*mustafa deneme için konuldu*/
			SELECT @SQL6 += '
				SELECT distinct ProductVariation.ProductID
				,min(ProductVariation.ImageUrl) over (partition by productvariationID) ImageUrl
				,ProductVariation.VariationValueID1
			FROM ProductVariation '
		else
			SELECT @SQL6 += '
				SELECT ProductVariation.ProductID,
				ProductVariation.ImageUrl,
				ProductVariation.VariationValueID1
                FROM ProductVariation (nolock) '

		SELECT @SQL6 += '
                INNER JOIN Product (nolock) ON Product.ProductID = ProductVariation.ProductID AND Product.ProductID IN (' + CAST(@ProductID AS NVARCHAR(Max)) + ')
                WHERE ProductVariation.ImageUrl is not null and isnull(ProductVariation.Active,1)=1
				'
	END
	ELSE
		SELECT @SQL6 += '
				SELECT null WHERE 1=0
				'
END

/* TRANTYPE 24 - ÜRÜN LİSTESİ (kategori/marka/arama sayfası): ürünler, toplam sayı, varyasyon filtre seçenekleri,
   filtre değerleri, liste varyasyonları ve boş yer tutucu kümeler (kolon sırası için) döner.
   NOT: "IF 1 = 2 AND x OR y" ifadesi (1=2 AND x) OR y olarak değerlendirilir; sonuçta sadece UseFiltering bit 2 belirleyicidir.
   NOT (gereksiz): @ListProductImages = 1000 dalı (ürün resimleri) pasif bırakılmış. */
IF @Trantype = 24
	AND isnull(@RelatedProductID, 0) = 0
BEGIN
	IF (@Mainpage = 1)
		SET @UseFiltering = 0

	IF @CompareShow = 1
		SET @UseFiltering = 0

	IF (CAST(@UseFiltering AS NVARCHAR) <> 0)
	BEGIN
		SELECT @SQL1a = '
select null where 1=0
'

		IF CAST(@UseFiltering AS NVARCHAR) & 8 = 8
			AND @GetFiltering = 1
		BEGIN
			SELECT @SQL2a = 
				' 
if exists(select top 1 VariationID from Product (nolock) where VariationID<>0) 
Begin
      SELECT * 
   INTO #TBLGERCEKVariation 
FROM(
   select  ProductVariation.VariationValueID1,ProductVariation.VariationValueID2  from  ProductVariation (nolock) INNER JOIN #PROVA   as TblTemp ON ProductVariation.ProductID = TblTemp.ProductID  where  ProductVariation.Active=1 
   ) AS x
   
   SELECT DISTINCT      VariationKeyLanguage.Name as VariationKeyName ,VariationValueLanguage.Name as VariationValueName ,VariationValue.VariationValueID,VariationValue.VariationValueID as VariationValueIDEnabled,VariationKey.DesignType as DesignType,VariationValue.Color as Color     FROM          VariationKey INNER JOIN                         VariationValueLanguage INNER JOIN                         VariationValue ON VariationValueLanguage.VariationValueID = VariationValue.VariationValueID ON                         VariationKey.VariationKeyID = VariationValue.VariationKeyID And VariationValue.deleted=0 INNER JOIN                         VariationKeyLanguage ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID And VariationKeyLanguage.LanguageCode = ''' 
				+ @LanguageCode + '''        And VariationValueLanguage.LanguageCode = ''' + @LanguageCode + '''     
       where VariationValue.VariationValueID in (select tbl.VariationValueID2 from #TBLGERCEKvariation as tbl) or VariationValue.VariationValueID in (select tbl.VariationValueID1 from #TBLGERCEKvariation as tbl) '

			SELECT @SQL2a += ' order by VariationKeyName,VariationValueName 
		IF OBJECT_ID(''tempdb..#TBLGERCEKvariation'') IS NOT NULL DROP TABLE #TBLGERCEKVariation
		End
		else
		select null where 1=0
		'
		END
		ELSE
			SELECT @SQL2a = '
select null where 1=0
'

		IF 1 = 2
			AND CAST(@UseFiltering AS NVARCHAR) & 4 = 4
			OR CAST(@UseFiltering AS NVARCHAR) & 2 = 2
		BEGIN
			SELECT @SQL3a = '
 SELECT     DISTINCT  FilterKey.FilterKeyID,
	  	 IIF(ISNULL(FilterKey.DesignType,0) = 1,0,  FilterValue.FilterValueID )as FilterValueID,
		  	 IIF(ISNULL(FilterKey.DesignType,0) = 1,0,  FilterValue.FilterValueID)as FilterValueIDEnabled,
isnull(FilterKey.SortNo,FilterKey.FilterKeyID) AS FilterKeySortNo,
 isnull(FilterValue.SortNo,10000) as FilterValueSortNo '

			SELECT @SQL3a += '	FROM          ( select * from #PROVA as TblProva  where 1=1 
	'

			SELECT @SQL3a += ')  as TempTbl  Inner Join
				ProductFilter ON   TempTbl.ProductID = ProductFilter.ProductID'

			SELECT @SQL3a += ' INNER JOIN FilterValue ON ProductFilter.FilterValueID = FilterValue.FilterValueID And FilterValue.deleted=0 And FilterValue.Active=1  
				INNER JOIN
				FilterValueLanguage ON FilterValue.FilterValueID = FilterValueLanguage.FilterValueID And FilterValueLanguage.LanguageCode = ''' + @LanguageCode + ''' 
				INNER JOIN
				FilterKey ON FilterValue.FilterKeyID = FilterKey.FilterKeyID And FilterKey.deleted=0 And FilterKey.Active=1 
				INNER JOIN
				FilterKeyLanguage ON FilterKey.FilterKeyID = FilterKeyLanguage.FilterKeyID And FilterKeyLanguage.LanguageCode =''' + @LanguageCode + ''' '

			IF 1 = 2
				AND CAST(@UseFiltering AS NVARCHAR) & 2 = 2
			BEGIN
				SELECT @SQL3a += '
			  union all 
 select distinct 0 as FilterKeyID,
 Brand.BrandID as FilterValueID,
 Brand.BrandID as FilterValueIDEnabled,
 0 as FilterKeySortNo,Brand.SortNo as FilterValueSortNo from Brand (nolock)
  inner join BrandLanguage (nolock) on Brand.BrandID=BrandLanguage.BrandID and LanguageCode=''' + @LanguageCode + '''
  inner join  ( select * from #PROVA as TblProva  where 1=1 
	'
				SELECT @SQL3a += ')    as TempTbl on TempTbl.BrandID=Brand.BrandID'
			END

			SELECT @SQL3a += ' ORDER BY FilterKeySortNo,
         FilterValueSortNo 
				  '
		END
		ELSE
			SELECT @SQL3a = '
select null where 1=0 
'
	END
	ELSE
		SELECT @SQL4 += '
select null where 1=0
select null where 1=0
select null where 1=0
'

	SELECT @SQL4 += '
select null where 1=0
select null where 1=0
select null where 1=0
select null where 1=0
select null where 1=0
select null where 1=0
select null where 1=0
'

	IF (
			@ProductShow = 2
			OR @ProductShow = 3
			)
		AND @VariationVisible = 1
	BEGIN
		SELECT @SQL4a = '
if(@CountProductIDs>0)
begin
SELECT   DISTINCT variationkey.keyIndex,TempTbl.ProductID,ISNULL(VariationKey.SortNo,1) as SortNo, VariationKeyLanguage.Name AS VariationKeyName, VariationKey.VariationKeyID, ISNULL(VariationKey.DesignType, 0) AS DesignType, TempTbl.StockType
 FROM #TBLGERCEK  as TempTbl 
 INNER JOIN VariationKey (nolock) ON TempTbl.VariationID = VariationKey.VariationID INNER JOIN VariationKeyLanguage ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID '

		IF (@MainPage = 1)
			SELECT @SQL4a += ' And TempTbl.MainPage=' + CAST(ISNULL(@Mainpage, 0) AS NVARCHAR)

		SELECT @SQL4a += '
WHERE     (VariationKeyLanguage.LanguageCode = ''' + @LanguageCode + ''') And (VariationKey.Active = 1) And (VariationKey.Deleted = 0)
order by variationkey.keyIndex
end
else
begin
select null where 1=0
end
'

		SELECT @SQL4a += 'if(@CountProductIDs>0)
begin
SELECT DISTINCT VariationValue1.SortNo,VariationValue1.VariationKeyID,VariationValue1.VariationValueID,VariationValueLanguage1.Name as VariationValueName,ProductVariation.ProductID,VariationValue1.ImageUrl, VariationValue1.Color,
case
when ProductVariation.VariationValueID2 is null   then ISNULL(ProductVariation.stockNumber,0)-ISNULL(ProductVariation.StockNumberBuffer,0)
'

		IF @CartTime = 1
			SELECT @SQL4a += '-ISNULL(tbl.CartQuantity,0) '

		SELECT @SQL4a += '
else null
End as  StockNumber
		from       ProductVariation (nolock) INNER JOIN
		  #TBLGERCEK  as TempTbl  ON TempTbl.ProductID = ProductVariation.ProductID 
			  LEFT join            VariationValue (nolock) as VariationValue1 on  VariationValue1.VariationValueID = ProductVariation.VariationValueID1 INNER JOIN
                         VariationValueLanguage (nolock) as VariationValueLanguage1 ON VariationValue1.VariationValueID =  VariationValueLanguage1 .VariationValueID   And  VariationValueLanguage1.LanguageCode =''' + @LanguageCode + ''''

		IF @carttime = 1
			SELECT @SQL4a += ' LEFT join (select CartDetail.Quantity as CartQuantity,ProductVariationID from CartDetail (nolock) where CartDetail.CartTime=1 And CartDetail.ExpiryDate>GETDATE()) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID '

		SELECT @SQL4a += '
						WHERE (ProductVariation.Active = 1)  '

		IF ISNULL(@Mainpage, 0) <> 0
			SELECT @SQL4a += ' And ISNULL(TempTbl.Mainpage,0)=' + CAST(ISNULL(@Mainpage, 0) AS NVARCHAR)

		SELECT @SQL4a += ' end
else
begin
select null where 1=0
end'
	END
	ELSE
		SELECT @SQL4a = '
select null where 1=0
select null where 1=0'

	IF @ListProductImages = 1000 /* Ürün Resimlerini Ekliyoruz 22.2.2017 ender pasife aldım */
	BEGIN
		SET @CategoryID = ISNULL(@CategoryID, 0)

		SELECT @SQL7 = ' Use ' + @QDB + ';'

		SELECT @SQL7 += 'if(@CountProductIDs>0)
begin
 SELECT DISTINCT ProductImages.ProductID,ProductImages.ImageUrl,ProductImages.SortNo, ISNULL(VariationValueID,0) as  VariationValueID FROM ProductImages (nolock) '

		IF (@CategoryID <> 0)
			SELECT @SQL7 += '   inner join  ProductCategory (nolock) ON ProductImages.ProductID = ProductCategory.ProductID	
inner join  Category (nolock) ON Category.CategoryID = ProductCategory.CategoryID '

		IF (@MainPage <> 0)
			SELECT @SQL7 += ' inner join  Product (nolock) ON ProductImages.ProductID = Product.ProductID	
'

		SELECT @SQL7 += ' WHERE UseInProductDetail=1 And ProductImages.Active=1'

		IF (@CategoryID <> 0)
			IF @AllProducts = 1
				SELECT @SQL7 += ' And Category.CategoryPath LIKE ''%,' + CAST(@CategoryID AS NVARCHAR) + ',%'''
			ELSE
				SELECT @SQL7 += ' And Category.CategoryID =' + CAST(@CategoryID AS NVARCHAR)

		IF (@MainPage <> 0)
			SELECT @SQL7 += ' And Product.MainPage=1'

		SELECT @SQL7 += ' order by ProductImages.SortNo,ImageUrl ASC 
			end
			else
			begin
			select null where 1=0
			end
			'
	END
	ELSE
	BEGIN
		SELECT @SQL7 = '
select null where 1=0
'
		SELECT @SQL5 = '
select null where 1=0
select null where 1=0'
	END
END
/* TRANTYPE 500 - ÜRÜN DETAY: ürün satırı + varyasyon anahtarları/değerleri (fiyatlı), filtreler, ön sipariş adresleri
   ve sepetteki varyasyonlar (@PreSales=1), SEO, çoklu fiyat, ilgili ürünler ve SEO etiketleri.
   TRANTYPE 501 - ürün detay varyasyon kümeleri (ürün detay ek kümeleri olmadan).
   NOT: @PreSales=1 iken adresler @CompanyID'ye, sepet satırları @CustomerID'ye göre gelir; bu değerler uygulamada
        oturumdan alınmalıdır (aksi halde başka firmanın adresleri görülebilir). */
ELSE IF @Trantype = 500
	OR @Trantype = 501
BEGIN
	IF @Trantype = 500
	BEGIN
		IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36)
			SELECT @SQLDetail = ' )A )AA WHERE PaymentRecordID=1  '

		/* tables 1 görseller (kullanılmıyor) */
		SELECT @SQLDetail += ' SELECT null where 1=11 '

		/* tables 2 (kullanılmıyor) */
		SELECT @SQLDetail += ' SELECT null where 1=11 '
	END

	IF @VariationDesignType <> 0
	BEGIN
		/* tables 3 variaton key */
		SELECT @SQLDetail += '
	SELECT distinct Product.ProductID,ISNULL(VariationKey.SortNo,1) as SortNo, VariationKeyLanguage.Name AS VariationKeyName, VariationKey.VariationKeyID, 
	Product.VariationDesignType AS DesignType, VariationLanguage.VariationName as VariationName,VariationLanguage.VariationLabel1,VariationLanguage.VariationLabel2
	FROM   Product (nolock) INNER JOIN VariationKey (nolock) ON Product.VariationID = VariationKey.VariationID INNER JOIN VariationKeyLanguage (nolock) ON VariationKey.VariationKeyID = VariationKeyLanguage.VariationKeyID 
	 inner join VariationLanguage (nolock) on VariationLanguage.VariationID = VariationKey.VariationID 
	  '

		SELECT @SQLDetail += '
	WHERE  (VariationKeyLanguage.LanguageCode = ''' + @LanguageCode + ''') AND (VariationLanguage.LanguageCode = ''' + @LanguageCode + ''') AND (VariationKey.Active = 1) AND (VariationKey.Deleted = 0) AND Product.ProductID=' + CAST(@ProductID AS NVARCHAR) + '
	
	DECLARE @VariationDesignType INT
	'

		/*Varyasyonda fiyat göster: Ürün detay2 varyasyonda fiyat göster seçiliyse @VariationDesignType=5 gibi davranıyor.*/
		IF @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 5) = power(CONVERT(BIGINT, 2), 5)
			SET @VariationDesignType = 5

		/* [SQLi] @VariationDesignType yukarıda sayı olarak doğrulandı */
		IF @VariationDesignType = 0
			SELECT @SQLDetail += ' 
		SET @VariationDesignType= (SELECT ISNULL(VariationDesignType,3) FROM Product (nolock) Where ProductID=' + CAST(@ProductID AS NVARCHAR) + ')'
		ELSE
			SELECT @SQLDetail += 'SET @VariationDesignType= ''' + cast(@VariationDesignType AS NVARCHAR) + ''''

		/* tables 4 variaton value */
		IF @VariationDesignType <> 3
		BEGIN
			SELECT @SQLDetail += '

	SELECT 
	VariationValue1.VariationKeyID as VariationKeyID1,VariationValue2.VariationKeyID as VariationKeyID2,
	ProductVariation.Barcode,concat(ProductVariation.VariationField1, ''#'', ProductVariation.VariationField2) as VariationField1,VariationValue1.VariationValueID as VariationValueID1,VariationValue2.VariationValueID as VariationValueID2 '
			SELECT @SQLDetail += ' ,ProductVariation.ImageUrl '
			SELECT @SQLDetail += ' ,VariationValueLanguage1.Name as VariationValue1,VariationValueLanguage2.Name as VariationValue2,ProductVariation.ProductVariationID, '

			/* Varyasyonda depo Gizleme */
			IF (
					isnull(@DepotID, '') <> ''
					OR isnull(@CompanyID, 0) <> 0
					)
				AND (
					@ParamUsingCompanyBrand = 1
					OR (
						isnull(@DepotID, '') <> ''
						AND @FromJson = 1
						)
					)
				and @ParamUsingCompanyBrand = 1
				SELECT @SQLDetail += '
		isnull(tblDepot.StockNumber,0)-ISNULL(tbl.CartQuantity,0) as StockNumber, '
			ELSE
				SELECT @SQLDetail += '
		ISNULL(ProductVariation.stockNumber,0)-ISNULL(ProductVariation.StockNumberBuffer,0)-ISNULL(tbl.CartQuantity,0) as StockNumber, '

			SELECT @SQLDetail += '
VariationValue1.SortNo as SortNo1 ,VariationValue2.SortNo as SortNo2,
 CAST(TblProva.Price * (1 - TblProva.Discount1 / 100) * (1 - TblProva.Discount2 / 100) * (1 - TblProva.Discount3 / 100) * (1 - TblProva.Discount4 / 100) * (1 - TblProva.Discount5 / 100) * (1 - TblProva.Discount6 / 100) * (1 - TblProva.Discount7 / 100) * (1 - TblProva.Discount8 / 100) * (1 - TblProva.Discount9 / 100) * (1 - TblProva.Discount10 / 100) * (1 - TblProva.Discount11 / 100) * (1 - TblProva.Discount12 / 100) * (1 - TblProva.Discount13 / 100) * (1 - TblProva.Discount14 / 100) AS decimal(18, 2)) AS Price
,
TblProva.PriceID,Currency.CurrencyToken,isnull(Product.PackageQuantity,1) as PackageQuantity, '

			IF @ProductSQLType = 3
			BEGIN
				SELECT @sqldetail += '0 AS retailprice,'
				SELECT @sqldetail += '0 AS PriceWithOrWithoutTax '
			END
			ELSE
			BEGIN
				IF @DBName = 'b2bsaygili'
					SELECT @sqldetail += ' 	CAST(TblProva.ActualPrice * ( 1- TblProva.SDiscount1/100)* ( 1- TblProva.SDiscount2/100)* ( 1- TblProva.SDiscount3/100)* ( 1- TblProva.SDiscount4/100)* ( 1- TblProva.SDiscount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPrice,'
				ELSE
				BEGIN
					SELECT @sqldetail += ' CAST((ISNULL(TblProva.RetailPrice,0)'

					IF @TaxInRatio = 1
						SELECT @sqldetail += '*(Product.TaxRatio+100)/100 '

					SELECT @sqldetail += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPrice, '
				END

				SELECT @sqldetail += ' 	CAST(TblProva.PriceWithOrWithoutTax * ( 1- TblProva.Discount1/100)* ( 1- TblProva.Discount2/100)* ( 1- TblProva.Discount3/100)* ( 1- TblProva.Discount4/100)* ( 1- TblProva.Discount5/100)* ( 1- TblProva.Discount6/100)* ( 1- TblProva.Discount7/100)* ( 1- TblProva.Discount8/100)* ( 1- TblProva.Discount9/100)* ( 1- TblProva.Discount10/100) * ( 1- TblProva.Discount11/100) * ( 1- TblProva.Discount12/100) * ( 1- TblProva.Discount13/100) * ( 1- TblProva.Discount14/100)  AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as PriceWithOrWithoutTax '
			END

			SELECT @SQLDetail += ' 		FROM  ProductVariation (nolock) '

			SELECT @sqldetail += '
			INNER JOIN
			 Product (nolock) ON Product.ProductID = ProductVariation.ProductID AND Product.ProductID=' + CAST(@ProductID AS NVARCHAR) + '
			 '

			/* Varyasyonda depo Gizleme */
			IF (
					isnull(@DepotID, '') <> ''
					OR isnull(@CompanyID, 0) <> 0
					)
				AND (
					@ParamUsingCompanyBrand = 1
					OR (
						isnull(@DepotID, '') <> ''
						AND @FromJson = 1
						)
					)
			BEGIN
				SELECT @SQLDetail += ' LEFT JOIN (SELECT SUM(ISNULL(Stock.Stocknumber, 0) - ISNULL(Stock.Stocknumberbuffer, 0)) AS StockNumber,Stock.ProductVariationID FROM Stock  (nolock) 
							 left JOIN CompanyBrand (nolock) ON Stock.DepotID = CompanyBrand.DepotID AND CompanyID=' + CAST(@CompanyID AS NVARCHAR) + ' '

				IF isnull(@UserAccountID, '') = ''
					OR @ParameterAdmin & power(CONVERT(BIGINT, 2), 33) = power(CONVERT(BIGINT, 2), 33)
					SELECT @SQLDetail += ' WHERE CompanyBrand.DepotID IS NULL  '

				SELECT @SQLDetail += ' GROUP BY Stock.ProductVariationID) AS tblDepot ON tblDepot.ProductVariationID=ProductVariation.ProductVariationID	'
			END

			SELECT @SQLDetail += '
				 LEFT JOIN   VariationValue as VariationValue1 on VariationValue1.VariationValueID = ProductVariation.VariationValueID1 
			'
			IF (@DBName = 'b2bssakimya' or @DBName = 'b2bwindoform')
				SELECT @SQLDetail += '
				 LEFT
			'
			ELSE
				SELECT @SQLDetail += '
				 INNER 
			'
			SELECT @SQLDetail += ' JOIN
	       VariationValueLanguage as VariationValueLanguage1 ON VariationValue1.VariationValueID = VariationValueLanguage1 .VariationValueID AND VariationValueLanguage1.LanguageCode =''' + @LanguageCode + '''
			 	 LEFT JOIN   VariationValue as VariationValue2 on VariationValue2.VariationValueID = ProductVariation.VariationValueID2 LEFT JOIN
	       VariationValueLanguage as VariationValueLanguage2 ON VariationValue2.VariationValueID = VariationValueLanguage2 .VariationValueID AND VariationValueLanguage2.LanguageCode =''' + @LanguageCode + '''
							 	 LEFT JOIN (SELECT CartDetail.Quantity as CartQuantity,ProductVariationID FROM CartDetail (nolock) where CartDetail.CartTime=1 AND CartDetail.ExpiryDate>GETDATE()
	      ) AS TBL on ProductVariation.ProductVariationID = tbl.ProductVariationID '

			/*Çağrı Varyasyon tablosunda fiyat da dönmesi için*/
			IF (@ProductSQLType = 4)
				SELECT @SQLDetail += '   left Join #PROVA TblProva on TblProva.ProductID=ProductVariation.ProductID and  ProductVariation.ProductVariationID=TblProva.ProductVariationID AND TblProva.CustomerGroupID = ' + CAST(ISNULL(@CustomerGroupID, 0) AS NVARCHAR(26)) + ''
			ELSE
				SELECT @SQLDetail += '	 left Join (select *,0 as discount6,0 as discount7,0 as discount8,0 as discount9,0 as discount10,0 as discount11,0 as discount12,0 as discount13,0 as discount14 from Price (nolock) ) TblProva on TblProva.ProductID=ProductVariation.ProductID and  ProductVariation.ProductVariationID=TblProva.ProductVariationID AND TblProva.CustomerGroupID = ' + CAST(ISNULL(@CustomerGroupID, 0) AS NVARCHAR(26)) + ' '

			SELECT @SQLDetail += '    left join Currency on TblProva.CurrencyID=Currency.CurrencyID
							WHERE
							(Product.Active = 1) AND (ProductVariation.Active = 1) AND (Product.Deleted = 0)  '

			IF (@DBName = 'b2bgernaztekstil')
				SELECT @SQLDetail += '  			and ProductVariation.StockNumber>0'

			IF (@DBName = 'b2bssakimya' or @DBName = 'b2bwindoform')
				SELECT @SQLDetail += '  			and ProductVariation.VariationID <>0'

			SELECT @SQLDetail += '  			Order by SortNo2, SortNo1,StockNumber desc'
		END /* @VariationDesignType<>3 */
		ELSE
			SELECT @SQLDetail += 'SELECT null where 1=0'
	END
	ELSE
		SELECT @SQLDetail += ' Select
		NULL as VariationKeyID1,NULL as VariationKeyID2,
		NULL as ProductID,NULL as SortNo, NULL AS VariationKeyName, NULL AS VariationKeyID, NULL AS DesignType, NULL as VariationName,NULL VariationLabel1,NULL VariationLabel2 where 1=0
		
		SELECT NULL as VariationValueID1,NULL as VariationValueID2,NULL as VariationValue1,NULL as VariationValue2,NULL as ProductVariationID,NULL ProductID,NULL  as StockNumber,NULL as SortNo1 ,NULL as SortNo2,NULL as Price,NULL as PriceID,NULL as CurrencyToken where 1=0
		 '

	IF @Trantype = 500
	BEGIN
		/* tables 5 filtreler */
		if (@ParameterProductDetail2 & 2097152 <> 2097152)
			SELECT @SQLDetail += '	
	SELECT
	ID,FilterKeyName,left(ListOfOrders,len(ListOfOrders)-1) as FilterValueName,FilterSortNo FROM
	(
	SELECT FilterSortNo,ID,FilterKeyName,
	(SELECT FilterValueName+'','' FROM 
	(
	SELECT DISTINCT FilterValueLanguage.Name AS FilterValueName, FilterValue.FilterKeyID, FilterValue.FilterValueID
	FROM   FilterValue (nolock) INNER JOIN
	       FilterValueLanguage (nolock) ON FilterValueLanguage.FilterValueID = FilterValue.FilterValueID INNER JOIN
	       ProductFilter (nolock) ON ProductFilter.FilterValueID = FilterValue.FilterValueID
	WHERE  FilterValue.active=1 AND FilterValue.deleted=0 AND (ProductFilter.ProductID = ' + CAST(@ProductID AS NVARCHAR(10)) + ') AND (FilterValueLanguage.LanguageCode = ''' + cast(@LanguageCode AS NVARCHAR) + 
				''')
	)
	as OrderTable where FilterKeyID=ID
	group by FilterValueName for xml path('''')) AS ListOfOrders
	 FROM
	(
	SELECT DISTINCT FilterKeyLanguage.Name AS FilterKeyName, FilterKey.DesignType, FilterKey.FilterKeyID as ID,ISNULL(FilterKey.SortNo,999) as FilterSortNo
	FROM   FilterValue (nolock) INNER JOIN
	       FilterKey (nolock) ON FilterKey.FilterKeyID = FilterValue.FilterKeyID INNER JOIN
	       FilterKeyLanguage (nolock) ON FilterKeyLanguage.FilterKeyID = FilterKey.FilterKeyID INNER JOIN
	       ProductFilter (nolock) ON ProductFilter.FilterValueID = FilterValue.FilterValueID
	WHERE  FilterValue.deleted=0  AND FilterKey.deleted=0 AND (ProductFilter.ProductID = ' + CAST(@ProductID AS NVARCHAR(10)) + ') AND (FilterKeyLanguage.LanguageCode = ''' + cast(@LanguageCode AS NVARCHAR) + ''')
	) as CustomerTable
	) AS TBLALL  order by FilterSortNo
	'
		else
			SELECT @SQLDetail += ' select null where 1=11 '

		/* tables 6 varyasyon ön sipariş cari adresleri */
		IF @PreSales = 1
		BEGIN
			SELECT @SQLDetail += ' SELECT  CustomerAddress.*, 0 as ProductID,  0 as ProductVariationID, 
	       0 as Quantity
	FROM   CustomerAddress  (nolock)  where CustomerAddress.CompanyID=' + CAST(@CompanyID AS NVARCHAR(50)) + ' order by CustomerAddress.sortno '

			/* tables 7 sepete eklenmiş varyasyonlar */
			SELECT @SQLDetail += ' SELECT  CartDetail.CustomerAddressID, CartDetail.ProductID, CartDetail.ProductVariationID, 
	       CartDetail.Quantity
	FROM   CartDetail  (nolock)  where CartDetail.CustomerID= ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
		END
		ELSE
		BEGIN
			SELECT @SQLDetail += 'select NULL AS CustomerAddressID,NULL AS CustomerID,NULL AS FirstName,NULL AS LastName,NULL AS CompanyName,NULL AS PhoneNumber,NULL AS BillingName,NULL AS BillingType,NULL AS TCCitizen,NULL AS TCCitizenNo,NULL AS TaxOffice,NULL AS TaxNo,NULL AS AddressDefinition,NULL AS CountryID,NULL AS CityID,NULL AS CountyID,NULL AS DistrictID,NULL AS PostCode,NULL AS Address,NULL AS Deleted,NULL AS CreateDate,NULL AS BillingAddress,NULL AS NameOnInvoice,NULL AS AppRowID,NULL AS AddressCode,NULL AS CustomerAppID,NULL AS CompanyID,NULL AS DepotCode,NULL AS Map,NULL AS FaxNumber,NULL AS IsDefault,NULL AS SortNo, NULL AS ProductID, NULL as ProductVariationID, NULL as Quantity where 1=0'

			SELECT @SQLDetail += 'select null where 1=0'
		END

		/* tables 8 seo */
		if (@PlatformID <> 1) /* kapalı sistemde seo gelmesin */
			SET @SQLDetail += ' SELECT SETitle as SeoTitle, SEKeywords as SeoKeyword, SEDescription as SeoDescription from productlanguage (nolock) where ProductID = ' + CAST(@ProductID AS NVARCHAR(50)) + ' and productlanguage.LanguageCode = ''' + cast(@LanguageCode AS NVARCHAR) + ''''
		else
			SELECT @SQLDetail += 'select null where 1=0'

		/* tables 10	multiprice */
		BEGIN
			SELECT @SQL6 += '
	IF exists(select MultiPrice from #PROVA as TblProva where MultiPrice=1)
	select PriceID,ProductID,FixedPurchaseCount,PackageLanguage.PackageName,MinQuantity,MaxQuantity,CurrencyToken,CurrencyToken as RetailPriceCurrencyToken, CAST(ISNULL(TblProva.ActualPrice, ISNULL(TblProva.Price, 0)) * 1.000 AS decimal(18, 2)) AS ActualPrice,  CAST(TblProva.Price * (1 - TblProva.Discount1 / 100) * (1 - TblProva.Discount2 / 100) * (1 - TblProva.Discount3 / 100) * (1 - TblProva.Discount4 / 100) * (1 - TblProva.Discount5 / 100) * (1 - TblProva.Discount6 / 100) * (1 - TblProva.Discount7 / 100) * (1 - TblProva.Discount8 / 100) * (1 - TblProva.Discount9 / 100) * (1 - TblProva.Discount10 / 100) * (1 - TblProva.Discount11 / 100) * (1 - TblProva.Discount12 / 100) * (1 - TblProva.Discount13 / 100) * (1 - TblProva.Discount14 / 100) AS decimal(18, 2)) AS Price,PriceCode, '

			SELECT @SQL6 += 'TblProva.Discount1,TblProva.Discount2,TblProva.Discount3,TblProva.Discount4,TblProva.Discount5,TblProva.Discount6,TblProva.Discount7,TblProva.Discount8,TblProva.Discount9,TblProva.Discount10,TblProva.Discount11,TblProva.Discount12,TblProva.Discount13 ,TblProva.Discount14 '

			SELECT @SQL6 += ' from #PROVA as TblProva '

			SELECT @SQL6 += ' LEFT JOIN  PackageLanguage (nolock) ON  PackageLanguage.PackageID=TblProva.PackageID and PackageLanguage.LanguageCode=''' + @LanguageCode + ''''

			IF @ParameterAdmin & power(CONVERT(BIGINT, 2), 36) = power(CONVERT(BIGINT, 2), 36) /* gulal için eklendi */
				SELECT @SQL6 += ' where PaymentRecordID=1'

			IF @DBName = 'b2bcetaform'
				SELECT @SQL6 += ' order by FixedPurchaseCount asc 
					else
					select null where 1=0
							'
			ELSE
				SELECT @SQL6 += ' order by Price asc 
					else
					select null where 1=0
							'
		END

		/* tables 11 ilgili ürünler id list (productrelatedcode). ismail. 22.8.23 */
		IF @ParameterProductDetail2 & power(CONVERT(BIGINT, 2), 20) = power(CONVERT(BIGINT, 2), 20)
		BEGIN
			SELECT @SQL6 += ' select ProductID from product (nolock) where ProductRelatedCode in (select ProductRelatedCode from product (nolock) where ProductID = ' + CAST(@ProductID AS NVARCHAR(50)) + ' and ProductRelatedCode <> '''') '
			SELECT @SQL6 += ' and ProductID <> ' + CAST(@ProductID AS NVARCHAR(50)) + ' '
		END
		ELSE
			SELECT @SQL6 += ' select null where 1=0 '

		/* tables 12 seo tag */
		IF (@ParameterAdmin & power(CONVERT(BIGINT, 2), 58) = power(CONVERT(BIGINT, 2), 58) and @PlatformID <> 1)
			SET @SQL6 += '  select stl.Name as SeoTagName,''/'' + url.FriendlyUrl as SeoTagUrl
										from ProductSeoTag (nolock) pst
										JOIN SeoTag (nolock) st on pst.SeoTagID = st.SeoTagID
										JOIN SeoTagLanguage (nolock) stl on stl.SeoTagID = st.SeoTagID and stl.LanguageCode = ''' + cast(@LanguageCode AS NVARCHAR) + '''
										JOIN UrlRewrite (nolock) ur on ur.ParameterID = st.SeoTagID
										JOIN UrlRewriteLanguage (nolock) url on url.UrlRewriteID = ur.UrlRewriteID and url.languagecode = stl.languagecode
										where ProductID = ' + CAST(@ProductID AS NVARCHAR(50));
		ELSE
			SELECT @SQL6 += ' select null where 1=0 '
	END
END

IF (@Trantype = 25)
BEGIN
	IF (@FromJson = 1)
	BEGIN
		SELECT @SQL6 += 
			' SELECT ProductVariation.ProductVariationID,
Product.ProductID,isnull(ProductVariation.Barcode,'''') as Barcode,ProductVariation.ProductVariationCode, isnull(ProductVariation.stockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0) as StockNumber,
isnull(VariationValueLanguage1.Name,'''') as VariationValue1,isnull(VariationValueLanguage2.Name,'''') as VariationValue2
FROM               Product  (nolock) INNER JOIN
                         ProductVariation (nolock) ON Product.ProductID = ProductVariation.ProductID 
                        LEFT JOIN
						  VariationValue (nolock)  as VariationValue1 ON ProductVariation.VariationValueID1 = VariationValue1.VariationValueID LEFT JOIN
                         VariationKey (nolock) as  VariationKey1 ON VariationValue1.VariationKeyID = VariationKey1.VariationKeyID 
						 LEFT JOIN VariationValueLanguage (nolock) as VariationValueLanguage1  ON VariationValue1.VariationValueID = VariationValueLanguage1.VariationValueID and(VariationValueLanguage1.LanguageCode = N''' 
			+ @LanguageCode + ''')  
						 LEFT JOIN
						  VariationValue  (nolock) as VariationValue2 ON ProductVariation.VariationValueID2 = VariationValue2.VariationValueID LEFT JOIN
                         VariationKey (nolock) as  VariationKey2 ON VariationValue2.VariationKeyID = VariationKey2.VariationKeyID 
						 LEFT JOIN VariationValueLanguage (nolock) as VariationValueLanguage2  ON VariationValue2.VariationValueID = VariationValueLanguage2.VariationValueID and(VariationValueLanguage2.LanguageCode = N''' + @LanguageCode + ''') 
                        Left join (select CartDetail.Quantity as CartQuantity,ProductVariationID from CartDetail (nolock) where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()
                        ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
						WHERE ProductVariation.VariationID<>0 and
						 (ProductVariation.Active = 1) and ProductVariation.ProductID in  (' + CAST(@ProductID AS NVARCHAR(max)) + ')'

		SELECT @sql6 += '

select distinct ProductID,CategoryLanguage.Name as CategoryName from ProductCategory (nolock)
inner join CategoryLanguage (nolock) on CategoryLanguage.CategoryID=ProductCategory.CategoryID
and CategoryLanguage.LanguageCode=N''' + @LanguageCode + '''
and ProductCategory.ProductID in  (' + CAST(@ProductID AS NVARCHAR(max)) + ')

select distinct ProductID,ImageUrl as MultiImageUrl from ProductImages (nolock)
where ProductID in (' + CAST(@ProductID AS NVARCHAR(max)) + ')
'
	END
END

/* ANA ÇALIŞTIRMA: Tran 24/25/500/501 vb. için en az bir arama kriteri varsa oluşturulan sorgu çalıştırılır
   (Tran 4 ve 28 hariç). */
IF (
		nullif(@MainProducts, 0) > 0
		OR isnull(@Season, '') <> ''
		OR ISNULL(@ProductID, '') <> ''
		OR ISNULL(@BrandID, '') <> ''
		OR ISNULL(@CategoryID, 0) <> 0
		OR (@BrandIDValues <> '')
		OR @ProductPropModelID IS NOT NULL
		OR @ProductPropBrandID IS NOT NULL
		OR @ProductCode <> ''
		OR @ManufacturerPartNumber <> ''
		OR @Mainpage = 1
		OR @Top <> 0
		OR isnull(@RelatedProductID, 0) <> 0
		OR isnull(@WidthID, '') <> ''
		OR isnull(@SeoTagID, '') <> ''
		)
	AND @trantype <> 4
	AND @Trantype <> 28 /*WP İÇİN OLUŞTURULAN PROCEDURE BURAYA GİRMESİN DİYE EKLENDİ*/
BEGIN
	/* [SQLi] exec() yerine parametreli sp_executesql */
	SET @SQLExec = CAST(@SQLGIRISDEGISKENLER AS NVARCHAR(MAX)) + @SQLTMPTABLEKONTROL + @SQLSIMULASYON + @SQLGERCEK + @SQL1a + @SQL2a + @SQL3a + @SQL4 + @SQL4a + @SQL7 + @SQL5 + @SQLDetail + @SQL6 + @SQLTMPTABLEKONTROL

	EXEC sp_executesql @SQLExec, @ExecParamDef
		,@p_PriceCode = @PriceCode, @p_SupplierName = @pv_SupplierName, @p_Season = @pv_Season
		,@p_OEMCode = @pv_OEMCode, @p_ManufacturerPartNumber = @pv_ManufacturerPartNumber
		,@p_ProductCode = @pv_ProductCode, @p_ProductShortCode = @pv_ProductShortCode
	/* SELECT @SQLExec */
END

/* TRANTYPE 23 - PROMOSYON LİSTESİ: ParameterCompany bit 12 açıksa aktif promosyon detaylarını döner; değilse boş SQL çalışır. */
IF @Trantype = 23
BEGIN
	SELECT @SQLGERCEK = ''

	IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
	BEGIN
		SELECT @SQLGERCEK += '
			use ' + @QDB + ';

			select
				Promotions.PromotionID,
				Promotions.Name,
				Promotions.Description,
				PromotionTypeID,
				ProductID,
				PromotionDetail.MinQuantity,
				PromotionDetail.MaxQuantity,
				PromotionDetail.PromotionValue
			from
				promotiondetail (nolock)
				inner join Promotions (nolock) on Promotions.PromotionID = PromotionDetail.PromotionID
			where promotions.active = 1 
			'

		IF isnull(@PromotionID, 0) <> 0
			SELECT @SQLGERCEK += ' and Promotions.PromotionID = ' + cast(@PromotionID AS NVARCHAR(10))
	END

	/* [SQLi] belgelenmemiş sp_sqlexec yerine sp_executesql */
	SET @SQLExec = CAST(@SQLGERCEK AS NVARCHAR(MAX))
	EXEC sp_executesql @SQLExec
END

/* TRANTYPE 4 - ÜRÜN DEPO STOKLARI: ürünün depolardaki stok miktarlarını döner.
   NOT: @ParameterStock bit 1024 kapalıysa @SQL6 yukarıda (USE olmadan) oluşmuş haliyle çalışır; o durumda sorgu
        prosedürün kendi veritabanında çalışır. Davranış korunmuştur. */
IF @Trantype = 4
BEGIN
	IF @ParameterStock & 1024 = 1024
	BEGIN
		SELECT @SQL6 = '
					use ' + @QDB + ';

					SELECT        Stock.ProductID,DepotLanguage.DepotName,	isnull(Stock.StockNumber,0)-isnull(Stock.StockNumberbuffer,0) as StockNumber,
					Depot.SortNo,depot.DepotID
					FROM  '

		/* Depo Gizle */
		SELECT @SQL6 += '  Stock  (nolock)	INNER JOIN
								 Depot (nolock) ON Stock.DepotID = Depot.DepotID And ISNULL(Depot.Active,1)=1   
								 INNER JOIN DepotLanguage (nolock) on Depot.DepotID=DepotLanguage.DepotID and LanguageCode=''' + cast(@LanguageCode AS NVARCHAR(10)) + '''
								 '

		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
		BEGIN
			SELECT @SQL6 += '  left join CompanyBrand (nolock) on CompanyBrand.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
			SELECT @SQL6 += ' AND Stock.DepotID =( ISNULL(CompanyBrand.DepotID, 0)) '
		END

		IF @CartTime = 1
			SELECT @SQL6 += '
								 LEFT join (select CartDetail.Quantity as CartQuantity,ProductID from CartDetail (nolock) where CartDetail.CartTime=1 And CartDetail.ExpiryDate>GETDATE()
								   ) as tbl on Stock.ProductID = tbl.ProductID 
								   '

		SELECT @SQL6 += ' where  1=1 '

		IF ISNULL(@ProductID, '') <> ''
			SELECT @SQL6 += ' and  Stock.ProductID in (' + CAST(@ProductID AS NVARCHAR(max)) + ')'

		IF @parameterStock & 16 != 16
			AND (
				@MinStockFilter <> '0'
				AND @MinStockFilter <> ''
				)
			SELECT @SQL6 += ' and  ISNULL(Stock.StockNumber, 0) - ISNULL(Stock.StockNumberbuffer, 0)>=' + CAST(@MinStockFilter AS NVARCHAR) + ' '

		IF (
				isnull(@DepotID, '') <> ''
				OR isnull(@CompanyID, 0) <> 0
				)
			AND (
				@ParamUsingCompanyBrand = 1
				OR (
					isnull(@DepotID, '') <> ''
					AND @FromJson = 1
					)
				)
			SELECT @SQL6 += '	and  CompanyBrand.DepotID is null '

		IF isnull(@UserAccountID, '') = '' and (@ParameterAdmin & power(2, 10) = POWER(2, 10)) /* bölgesel stok */
			SELECT @SQL6 += '
			AND (ISNULL(Depot.ParameterDepot, 0) & 16) = 0
          AND EXISTS
          (
              SELECT 1
              FROM Company AS C WITH (NOLOCK)
              WHERE C.CompanyID = ' + CAST(@CompanyID AS NVARCHAR(20)) + '
                AND
                (
                    ISNULL(C.RegionID, 0) = 0
                    OR EXISTS
                    (
                        SELECT 1
                        FROM STRING_SPLIT(Depot.RegionID, '','') AS R
                        WHERE TRY_CAST(LTRIM(RTRIM(R.value)) AS INT) = C.RegionID
                    )
                )
          )'

		SELECT @SQL6 += ' order by SortNo '
	END

	EXEC sp_executesql @sql6
END

/* TRANTYPE 28 - DIŞ ENTEGRASYON (WP) FİYAT/STOK: #PROVA'daki ürünler için kredi kartı, havale, liste ve KDV'li fiyat,
   iskontolar ve depo toplam stoğu döner. */
IF @Trantype = 28
BEGIN
	SELECT @SQLGERCEK = '
        SELECT
            TblProva.ProductID'

	SELECT @SQLGERCEK += '
    ,CAST(TblProva.Price *
        (1 - TblProva.Discount1 / 100)
        * (1 - TblProva.Discount2 / 100)
        * (1 - TblProva.Discount3 / 100)
        * (1 - TblProva.Discount4 / 100)
        * (1 - TblProva.Discount5 / 100)
        * (1 - TblProva.Discount6 / 100)
        * (1 - TblProva.Discount7 / 100)
        * (1 - TblProva.Discount8 / 100)
        * (1 - TblProva.Discount9 / 100)
        * (1 - TblProva.Discount10 / 100)
        * (1 - TblProva.Discount11 / 100)
        * (1 - TblProva.Discount12 / 100)
        * (1 - TblProva.Discount13 / 100)
        * (1 - TblProva.Discount14 / 100)
        * ((isnull(Brand.Ratio, 0) + 100) / 100) AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')
    ) AS CreditPrice '
	SELECT @SQLGERCEK += ' ,CAST(TblProva.Price *
    (1 - TblProva.Discount1 / 100)
    * (1 - TblProva.Discount2 / 100)
    * (1 - TblProva.Discount3 / 100)
    * (1 - TblProva.Discount4 / 100)
    * (1 - TblProva.Discount5 / 100)
    * (1 - TblProva.Discount6 / 100)
    * (1 - TblProva.Discount7 / 100)
    * (1 - TblProva.Discount8 / 100)
    * (1 - TblProva.Discount9 / 100)
    * (1 - TblProva.Discount10 / 100)
    * (1 - TblProva.Discount11 / 100)
    * (1 - TblProva.Discount12 / 100)
    * (1 - TblProva.Discount13 / 100)
    * (1 - TblProva.Discount14 / 100)
    * ((isnull(Brand.TransferRatio, 0) + 100) / 100) AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS TransferPrice '
	SELECT @SQLGERCEK += '
    ,CAST(ISNULL(TblProva.Price, 0) * 1.000 AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS PriceNormal '

	SELECT @SQLGERCEK += '
    ,TblProva.CurrencyID
    ,TblProva.CurrencyToken '

	SELECT @SQLGERCEK += '
        ,CASE
            WHEN NOT EXISTS (SELECT 1 FROM Depot (nolock))
                THEN ISNULL(Product.StockNumber, 0)
            ELSE ISNULL((
                SELECT SUM(ISNULL(s.StockNumber, 0) - ISNULL(s.StockNumberBuffer, 0))
                FROM   Stock (nolock) s
                INNER JOIN Depot (nolock) d
                    ON  s.DepotID = d.DepotID
                    AND ISNULL(d.Active, 1) = 1
                    AND ISNULL(d.ParameterDepot, 0) & 2 != 2
                WHERE s.ProductID = TblProva.ProductID
            ), 0)
        END AS Stock '

	SELECT @SQLGERCEK += '
        ,CAST(TblProva.Price *
            (1 - TblProva.Discount1 / 100)
            * (1 - TblProva.Discount2 / 100)
            * (1 - TblProva.Discount3 / 100)
            * (1 - TblProva.Discount4 / 100)
            * (1 - TblProva.Discount5 / 100)
            * (1 - TblProva.Discount6 / 100)
            * (1 - TblProva.Discount7 / 100)
            * (1 - TblProva.Discount8 / 100)
            * (1 - TblProva.Discount9 / 100)
            * (1 - TblProva.Discount10 / 100)
            * (1 - TblProva.Discount11 / 100)
            * (1 - TblProva.Discount12 / 100)
            * (1 - TblProva.Discount13 / 100)
            * (1 - TblProva.Discount14 / 100)
            * ((isnull(Brand.Ratio, 0) + 100) / 100)'
	IF @TaxInRatio NOT IN (1, 2)
		SELECT @SQLGERCEK += '
            * ((ISNULL(Product.TaxRatio, 0) + 100) / 100)'
	SELECT @SQLGERCEK += ' AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS CreditPriceWithTax
        ,ISNULL(Product.TaxRatio, 0) AS TaxRatio
        ,CAST(ISNULL(TblProva.RetailPrice, 0) AS DECIMAL(18, ' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) AS ListPrice
        ,TblProva.RetailPriceCurrencyToken AS ListPriceCurrencyToken
        ,TblProva.Discount1, TblProva.Discount2, TblProva.Discount3, TblProva.Discount4, TblProva.Discount5
        ,TblProva.Discount6, TblProva.Discount7, TblProva.Discount8, TblProva.Discount9, TblProva.Discount10
        ,TblProva.Discount11, TblProva.Discount12, TblProva.Discount13, TblProva.Discount14
    FROM #PROVA AS TblProva
    INNER JOIN Product (nolock) ON TblProva.ProductID = Product.ProductID
    LEFT JOIN  Brand   (nolock) ON Product.BrandID    = Brand.BrandID
    '

	/* [SQLi] exec() yerine parametreli sp_executesql */
	SET @SQLExec = CAST(@SQLGIRISDEGISKENLER AS NVARCHAR(MAX)) + @SQLTMPTABLEKONTROL + @SQLSIMULASYON + @SQLGERCEK + @SQLTMPTABLEKONTROL
	EXEC sp_executesql @SQLExec, @ExecParamDef
		,@p_PriceCode = @PriceCode, @p_SupplierName = @pv_SupplierName, @p_Season = @pv_Season
		,@p_OEMCode = @pv_OEMCode, @p_ManufacturerPartNumber = @pv_ManufacturerPartNumber
		,@p_ProductCode = @pv_ProductCode, @p_ProductShortCode = @pv_ProductShortCode

	RETURN
END

/* TRANTYPE 99 - ARAMA LİMİTİ: müşterinin kalan arama hakkını 1 azaltır ve kalan hakkı döner (-1 = limitsiz).
   NOT: @CustomerID uygulamada oturumdan gelmelidir; aksi halde başka müşterinin hakkı düşürülebilir. */
IF @Trantype = 99
BEGIN
	SELECT @SQL6 = '
		use ' + @QDB + ';
	'
	SELECT @SQL6 += '
		UPDATE Customer
		SET RemainingSearchLimit =
			CASE 
				WHEN ISNULL(SearchLimit, 0) <= 0 THEN 0
				WHEN ISNULL(RemainingSearchLimit, SearchLimit) - 1 < 0 THEN 0
				ELSE ISNULL(RemainingSearchLimit, SearchLimit) - 1
			END
		WHERE SearchLimit IS NOT NULL
		AND CustomerId = @CustomerID;
	'
	SELECT @SQL6 += '
		SELECT
			CASE 
				WHEN SearchLimit IS NULL THEN -1
				ELSE RemainingSearchLimit
			END AS RemainingSearchLimit
		FROM customer
		WHERE customerId = @CustomerID
	'

	EXEC sp_executesql 
		@SQL6,
		N'@CustomerID UNIQUEIDENTIFIER',
		@CustomerID
END

SET NOCOUNT OFF;
GO