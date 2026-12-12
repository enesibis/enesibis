SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* Örnek Kullanımlar:

     TranType 0 : Kullanılabilir rapor tipleri
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 0

     TranType 1 : Filtre bazlı genel rapor (Mevsim bazında adet)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 1, @CompanyID = 409, @FilterKeyID = 3

     TranType 2 : Sipariş grafiği (tarih aralığında günlük chart line data)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 2, @CompanyID = 409, @FilterKeyID = 3, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 3 : Genel sipariş trend grafiği (filtresiz, tarih bazlı)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 3, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 4 : Tüm filtre bazlı pie chart raporu (her filtre grubu ayrı)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 4, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 5 : Marka bazlı sipariş raporu (bar chart)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 5, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 6 : Kategori bazlı sipariş raporu (bar/pie chart)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 6, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 7 : En çok sipariş edilen ürünler (Top 20, varsayılan)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 7, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30'

     TranType 7 : En çok sipariş edilen ürünler (Top 10, özel)
     EXEC _FrontProcReport @DBName = N'b2bfyk', @TranType = 7, @CompanyID = 409, @StartDate = '2023-01-01', @EndDate = '2026-03-30', @Top = 10
   ============================================================================ */
/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _FrontProcReport
   Prosedür büyük ölçüde güvenli yazılmış: rapor sorguları QUOTENAME'li DB adı (@qDB) ve sp_executesql parametreleri
   (@pCompanyID, @pFilterKeyID, @pStartDate, @pEndDate, @pLanguageCode, @pTop) kullanıyor.
   Düzeltilen SQL injection noktası:
     @DBName -> @sDB : kolon/tablo varlık kontrolü yapan @MetaSQL içinde N'...' metnine TIRNAK KAÇIŞI OLMADAN ~40 kez
                       ekleniyordu. 123 karakterlik özel bir @DBName değeriyle başka bir veritabanındaki tablo silinebildi
                       (test edildi). Artık tek tırnaklar kaçışlanıyor; normal DB adlarında üretilen SQL birebir aynı.
   Dönen kolonlar ve sonuç kümeleri değiştirilmedi.
   NOT: @CompanyID dışarıdan geliyor; uygulama bu değeri oturumdaki firmadan almalı, aksi halde başka firmanın
        sipariş raporları görülebilir (IDOR).
   NOT: SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED kirli okuma yapar; raporda henüz geri alınmış
        siparişler de görülebilir. Bilinçli tercih olarak bırakıldı.
   ================================================================================================== */
ALTER PROC [dbo].[_FrontProcReport]
    @DBName       SYSNAME,
    @TranType     TINYINT,
    @CompanyID    INT            = NULL,
    @FilterKeyID  INT            = NULL,
    @StartDate    NVARCHAR(10)   = NULL,
    @EndDate      NVARCHAR(10)   = NULL,
    @Top          INT            = 20,
    @LanguageCode VARCHAR(3)     = 'TR'
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

    DECLARE @SQL    NVARCHAR(MAX) = N'';
    DECLARE @qDB    NVARCHAR(256) = QUOTENAME(@DBName);
    /* GÜVENLİK: @sDB, @MetaSQL içinde N'...' metnine eklendiği için tek tırnakları kaçışlanır (önceden kaçışsızdı -> SQL injection).
       NVARCHAR(256) -> NVARCHAR(600): kaçış sonrası uzunluk artabilir; normal adlarda değer aynıdır. */
    DECLARE @sDB    NVARCHAR(600) = REPLACE(REPLACE(REPLACE(@DBName, N'[', N''), N']', N''), N'''', N'''''');
    DECLARE @StartD DATE          = NULL;
    DECLARE @EndD   DATE          = NULL;

    IF NULLIF(LTRIM(RTRIM(@StartDate)), N'') IS NOT NULL AND ISDATE(@StartDate) = 1
        SET @StartD = CONVERT(date, @StartDate, 120);

    IF NULLIF(LTRIM(RTRIM(@EndDate)), N'') IS NOT NULL AND ISDATE(@EndDate) = 1
        SET @EndD = CONVERT(date, @EndDate, 120);

    IF @FilterKeyID IS NULL AND @TranType IN (1, 2)
    BEGIN
        RAISERROR('FilterKeyID is required.', 16, 1);
        RETURN;
    END

    IF @TranType IN (2, 3, 4, 5, 6, 7) AND (@StartD IS NULL OR @EndD IS NULL)
    BEGIN
        RAISERROR('StartDate and EndDate are required for TranType 2-7.', 16, 1);
        RETURN;
    END

    IF @TranType IN (3, 4, 5, 6, 7) AND @CompanyID IS NULL
    BEGIN
        RAISERROR('CompanyID is required for TranType 3-7.', 16, 1);
        RETURN;
    END

    /* TRANTYPE 0 - RAPOR TİPLERİ: (TranType, Description) kolonlarıyla boş küme döner.
       NOT: Açıklamada "kullanılabilir rapor tipleri" deniyor ama liste doldurulmamış (WHERE 1 = 0). */
    IF @TranType = 0
    BEGIN
        SELECT CAST(NULL AS int) AS TranType, CAST(NULL AS nvarchar(200)) AS [Description] WHERE 1 = 0;
        RETURN;
    END

    /* ŞEMA KONTROLÜ: hedef veritabanında ilgili tablo/kolonların olup olmadığı okunur; sorgular buna göre kurulur.
       NOT: 0-7 dışındaki TranType değerlerinde bu kontrol çalışır ama hiçbir sonuç dönmez. */
    DECLARE @hasOrderDate        BIT = 0;
    DECLARE @hasOrderDeleted     BIT = 0;
    DECLARE @hasOrderStatusID    BIT = 0;
    DECLARE @hasOrderStatus      BIT = 0;
    DECLARE @hasOS_StatusType    BIT = 0;
    DECLARE @hasOS_StatusModel   BIT = 0;
    DECLARE @hasProductFilter    BIT = 0;
    DECLARE @hasFilterValue      BIT = 0;
    DECLARE @hasFilterValueLang  BIT = 0;
    DECLARE @hasFilterKey        BIT = 0;
    DECLARE @hasFilterKeyLang    BIT = 0;
    DECLARE @hasBrand            BIT = 0;
    DECLARE @hasProductCategory  BIT = 0;
    DECLARE @hasCategory         BIT = 0;
    DECLARE @hasCategoryLanguage BIT = 0;
    DECLARE @hasProductLanguage  BIT = 0;
    DECLARE @hasParrentID        BIT = 0;
    DECLARE @hasParentID         BIT = 0;
    DECLARE @hasOD_D1  BIT = 0, @hasOD_D2  BIT = 0, @hasOD_D3  BIT = 0;
    DECLARE @hasOD_D4  BIT = 0, @hasOD_D5  BIT = 0, @hasOD_D6  BIT = 0;
    DECLARE @hasOD_D7  BIT = 0, @hasOD_D8  BIT = 0, @hasOD_D9  BIT = 0;
    DECLARE @hasOD_D10 BIT = 0, @hasOD_D11 BIT = 0, @hasOD_D12 BIT = 0;
    DECLARE @hasOD_D13 BIT = 0, @hasOD_D14 BIT = 0, @hasOD_D15 BIT = 0;
    DECLARE @hasOD_TaxRatio BIT = 0;
    DECLARE @hasO_D1   BIT = 0, @hasO_D2   BIT = 0, @hasO_D3   BIT = 0;
    DECLARE @hasO_D4   BIT = 0, @hasO_D5   BIT = 0;

    /* DİKKAT: Baştaki CAST(... AS NVARCHAR(MAX)) şart. Aksi halde sağdaki ifade */
    /* yalnızca nvarchar literalleri + @sDB (nvarchar(256)) içerdiği için */
    /* nvarchar(4000) olarak tiplenir ve metin 4000. karakterde SESSİZCE kırpılır */
    /* (değişkenin NVARCHAR(MAX) olması bunu engellemez). Kırpılan metin */
    /* "IS NOT NULL" ortasında koptuğu için Msg 4145 ... near 'I' hatası verir. */
    /* Bu blok şu an ~5200 karakter, yani limitin üzerinde. */
    DECLARE @MetaSQL NVARCHAR(MAX) = CAST(N'' AS NVARCHAR(MAX)) + N'
    SELECT
        @hasOrderDate        = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'',          N''OrderDate'')     IS NOT NULL THEN 1 ELSE 0 END),
        @hasOrderDeleted     = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'',          N''Deleted'')       IS NOT NULL THEN 1 ELSE 0 END),
        @hasOrderStatusID    = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'',          N''OrderStatusID'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOrderStatus      = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.OrderStatus'')                          IS NOT NULL THEN 1 ELSE 0 END),
        @hasOS_StatusType    = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderStatus'',      N''StatusType'')    IS NOT NULL THEN 1 ELSE 0 END),
        @hasOS_StatusModel   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderStatus'',      N''StatusModel'')   IS NOT NULL THEN 1 ELSE 0 END),
        @hasProductFilter    = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.ProductFilter'')       IS NOT NULL THEN 1 ELSE 0 END),
        @hasFilterValue      = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.FilterValue'')         IS NOT NULL THEN 1 ELSE 0 END),
        @hasFilterValueLang  = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.FilterValueLanguage'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasFilterKey        = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.FilterKey'')           IS NOT NULL THEN 1 ELSE 0 END),
        @hasFilterKeyLang    = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.FilterKeyLanguage'')   IS NOT NULL THEN 1 ELSE 0 END),
        @hasBrand            = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.Brand'')               IS NOT NULL THEN 1 ELSE 0 END),
        @hasProductCategory  = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.ProductCategory'')     IS NOT NULL THEN 1 ELSE 0 END),
        @hasCategory         = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.Category'')            IS NOT NULL THEN 1 ELSE 0 END),
        @hasCategoryLanguage = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.CategoryLanguage'')    IS NOT NULL THEN 1 ELSE 0 END),
        @hasProductLanguage  = MAX(CASE WHEN OBJECT_ID(N'''  + @sDB + N'.dbo.ProductLanguage'')     IS NOT NULL THEN 1 ELSE 0 END),
        @hasParrentID        = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.Category'',           N''ParrentID'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasParentID         = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.Category'',           N''ParentID'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D1  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount1'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D2  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount2'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D3  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount3'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D4  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount4'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D5  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount5'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D6  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount6'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D7  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount7'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D8  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount8'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D9  = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount9'')  IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D10 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount10'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D11 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount11'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D12 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount12'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D13 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount13'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D14 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount14'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_D15 = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''Discount15'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasOD_TaxRatio = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.OrderDetail'', N''TaxRatio'')   IS NOT NULL THEN 1 ELSE 0 END),
        @hasO_D1   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'', N''Discount1'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasO_D2   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'', N''Discount2'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasO_D3   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'', N''Discount3'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasO_D4   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'', N''Discount4'') IS NOT NULL THEN 1 ELSE 0 END),
        @hasO_D5   = MAX(CASE WHEN COL_LENGTH(N''' + @sDB + N'.dbo.[Order]'', N''Discount5'') IS NOT NULL THEN 1 ELSE 0 END)
    FROM (SELECT 1 AS x) AS dummy;';

    EXEC sp_executesql @MetaSQL,
        N'@hasOrderDate BIT OUTPUT, @hasOrderDeleted BIT OUTPUT, @hasOrderStatusID BIT OUTPUT,
          @hasOrderStatus BIT OUTPUT, @hasOS_StatusType BIT OUTPUT, @hasOS_StatusModel BIT OUTPUT,
          @hasProductFilter BIT OUTPUT, @hasFilterValue BIT OUTPUT,
          @hasFilterValueLang BIT OUTPUT, @hasFilterKey BIT OUTPUT, @hasFilterKeyLang BIT OUTPUT,
          @hasBrand BIT OUTPUT, @hasProductCategory BIT OUTPUT, @hasCategory BIT OUTPUT,
          @hasCategoryLanguage BIT OUTPUT, @hasProductLanguage BIT OUTPUT,
          @hasParrentID BIT OUTPUT, @hasParentID BIT OUTPUT,
          @hasOD_D1 BIT OUTPUT, @hasOD_D2 BIT OUTPUT, @hasOD_D3 BIT OUTPUT,
          @hasOD_D4 BIT OUTPUT, @hasOD_D5 BIT OUTPUT, @hasOD_D6 BIT OUTPUT,
          @hasOD_D7 BIT OUTPUT, @hasOD_D8 BIT OUTPUT, @hasOD_D9 BIT OUTPUT,
          @hasOD_D10 BIT OUTPUT, @hasOD_D11 BIT OUTPUT, @hasOD_D12 BIT OUTPUT,
          @hasOD_D13 BIT OUTPUT, @hasOD_D14 BIT OUTPUT, @hasOD_D15 BIT OUTPUT,
          @hasOD_TaxRatio BIT OUTPUT,
          @hasO_D1 BIT OUTPUT, @hasO_D2 BIT OUTPUT, @hasO_D3 BIT OUTPUT,
          @hasO_D4 BIT OUTPUT, @hasO_D5 BIT OUTPUT',
        @hasOrderDate OUTPUT, @hasOrderDeleted OUTPUT, @hasOrderStatusID OUTPUT,
        @hasOrderStatus OUTPUT, @hasOS_StatusType OUTPUT, @hasOS_StatusModel OUTPUT,
        @hasProductFilter OUTPUT, @hasFilterValue OUTPUT,
        @hasFilterValueLang OUTPUT, @hasFilterKey OUTPUT, @hasFilterKeyLang OUTPUT,
        @hasBrand OUTPUT, @hasProductCategory OUTPUT, @hasCategory OUTPUT,
        @hasCategoryLanguage OUTPUT, @hasProductLanguage OUTPUT,
        @hasParrentID OUTPUT, @hasParentID OUTPUT,
        @hasOD_D1 OUTPUT, @hasOD_D2 OUTPUT, @hasOD_D3 OUTPUT,
        @hasOD_D4 OUTPUT, @hasOD_D5 OUTPUT, @hasOD_D6 OUTPUT,
        @hasOD_D7 OUTPUT, @hasOD_D8 OUTPUT, @hasOD_D9 OUTPUT,
        @hasOD_D10 OUTPUT, @hasOD_D11 OUTPUT, @hasOD_D12 OUTPUT,
        @hasOD_D13 OUTPUT, @hasOD_D14 OUTPUT, @hasOD_D15 OUTPUT,
        @hasOD_TaxRatio OUTPUT,
        @hasO_D1 OUTPUT, @hasO_D2 OUTPUT, @hasO_D3 OUTPUT,
        @hasO_D4 OUTPUT, @hasO_D5 OUTPUT;

    DECLARE @DateCol   NVARCHAR(50) = CASE WHEN @hasOrderDate  = 1 THEN N'o.OrderDate' ELSE N'o.CreateDate' END;
    DECLARE @ParentCol NVARCHAR(20) = CASE WHEN @hasParrentID  = 1 THEN N'ParrentID'   ELSE N'ParentID'     END;

    /* ==================================================================== */
    /* Net tutar: satır iskontoları (OrderDetail.Discount1..15) ve ardından */
    /* sipariş başlığı iskontoları (Order.Discount1..5) kademeli uygulanır. */
    /* ==================================================================== */
    DECLARE @NetAmount NVARCHAR(MAX) = N'od.Price * od.Quantity';
    IF @hasOD_D1  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount1,  0) / 100.0)';
    IF @hasOD_D2  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount2,  0) / 100.0)';
    IF @hasOD_D3  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount3,  0) / 100.0)';
    IF @hasOD_D4  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount4,  0) / 100.0)';
    IF @hasOD_D5  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount5,  0) / 100.0)';
    IF @hasOD_D6  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount6,  0) / 100.0)';
    IF @hasOD_D7  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount7,  0) / 100.0)';
    IF @hasOD_D8  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount8,  0) / 100.0)';
    IF @hasOD_D9  = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount9,  0) / 100.0)';
    IF @hasOD_D10 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount10, 0) / 100.0)';
    IF @hasOD_D11 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount11, 0) / 100.0)';
    IF @hasOD_D12 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount12, 0) / 100.0)';
    IF @hasOD_D13 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount13, 0) / 100.0)';
    IF @hasOD_D14 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount14, 0) / 100.0)';
    IF @hasOD_D15 = 1 SET @NetAmount += N' * (1.0 - ISNULL(od.Discount15, 0) / 100.0)';
    IF @hasO_D1   = 1 SET @NetAmount += N' * (1.0 - ISNULL(o.Discount1,   0) / 100.0)';
    IF @hasO_D2   = 1 SET @NetAmount += N' * (1.0 - ISNULL(o.Discount2,   0) / 100.0)';
    IF @hasO_D3   = 1 SET @NetAmount += N' * (1.0 - ISNULL(o.Discount3,   0) / 100.0)';
    IF @hasO_D4   = 1 SET @NetAmount += N' * (1.0 - ISNULL(o.Discount4,   0) / 100.0)';
    IF @hasO_D5   = 1 SET @NetAmount += N' * (1.0 - ISNULL(o.Discount5,   0) / 100.0)';

    /* KDV: OrderDetail.Price KDV HARİÇ tutulur. Rapor tutarının sipariş */
    /* tutarıyla örtüşmesi için, tüm iskontolar uygulandıktan SONRAKİ net */
    /* tutar KDV oranıyla çarpılır. Doğrulama: iki tenant'ta 16 siparişin */
    /* 16'sında  Order.Total = Σ(Price*Quantity*iskontolar) * (1+TaxRatio/100) */
    /* eşitliği kuruşuna kadar tuttu. */
    IF @hasOD_TaxRatio = 1
        SET @NetAmount = N'(' + @NetAmount + N') * (1.0 + ISNULL(od.TaxRatio, 0) / 100.0)';

    /* ==================================================================== */
    /* Sipariş bazlı ortak filtreler: silinmiş kayıtlar ile iptal/iade/hata */
    /* statüsündeki ve teklif akışındaki siparişler rapor dışında bırakılır. */
    /* Her iki blok da ilgili kolon/tablo yoksa üretilmez. */
    /* ==================================================================== */
    DECLARE @OrderFilter NVARCHAR(MAX) = N'';

    IF @hasOrderDeleted = 1
        SET @OrderFilter += N'
  AND ISNULL(o.Deleted, 0) <> 1';

    IF @hasOrderStatusID = 1 AND @hasOrderStatus = 1
       AND (@hasOS_StatusType = 1 OR @hasOS_StatusModel = 1)
    BEGIN
        DECLARE @StatusExclude NVARCHAR(500) = N'';

        IF @hasOS_StatusType = 1
            SET @StatusExclude += N'os.StatusType = -1';

        IF @hasOS_StatusModel = 1
            SET @StatusExclude += CASE WHEN @StatusExclude = N'' THEN N'' ELSE N' OR ' END
                                + N'os.StatusModel = 1';

        SET @OrderFilter += N'
  AND NOT EXISTS (
          SELECT 1
          FROM ' + @qDB + N'.dbo.OrderStatus os WITH (NOLOCK)
          WHERE os.ID = o.OrderStatusID
            AND (' + @StatusExclude + N')
      )';
    END

    DECLARE @DateFilter NVARCHAR(500) = N'';
    IF @TranType IN (2, 3, 4, 5, 6, 7)
        SET @DateFilter = N'
  AND ' + @DateCol + N' >= @pStartDate
  AND ' + @DateCol + N' <  DATEADD(day, 1, @pEndDate)';

    DECLARE @ParamDef NVARCHAR(500) =
        N'@pCompanyID INT, @pFilterKeyID INT, @pStartDate DATE, @pEndDate DATE, @pLanguageCode VARCHAR(3), @pTop INT';

    /* TRANTYPE 1 - FİLTRE BAZLI GENEL RAPOR: seçilen filtre anahtarının (@FilterKeyID) değerlerine göre sipariş adetleri + 'Total' satırı.
       Tarih filtresi uygulanmaz.
       NOT: @CompanyID zorunlu değil; NULL gelirse "o.CompanyID = NULL" hiçbir satır döndürmez. */
    IF @TranType = 1
    BEGIN
        IF @hasProductFilter = 0 OR @hasFilterValue = 0 OR @hasFilterValueLang = 0
        BEGIN
            SELECT CAST(NULL AS nvarchar(200)) AS [FilterValue], CAST(NULL AS int) AS [Quantity] WHERE 1 = 0;
            RETURN;
        END

        SET @SQL = N'
SELECT
    CASE WHEN GROUPING(fvl.Name) = 1 THEN ''Total'' ELSE fvl.Name END AS [FilterValue],
    CAST(SUM(od.Quantity) AS INT) AS [Quantity]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK)   ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.ProductFilter pf       WITH (NOLOCK)   ON od.ProductID = pf.ProductID
INNER JOIN ' + @qDB + N'.dbo.FilterValue fv         WITH (NOLOCK)   ON pf.FilterValueID = fv.FilterValueID
INNER JOIN ' + @qDB + N'.dbo.FilterValueLanguage fvl WITH (NOLOCK)
       ON fv.FilterValueID = fvl.FilterValueID
      AND fvl.LanguageCode = @pLanguageCode
WHERE o.CompanyID     = @pCompanyID
  AND fv.FilterKeyID  = @pFilterKeyID
  AND fv.Active       = ''1''
  AND fv.Deleted      = ''0''' + @OrderFilter + N'
GROUP BY ROLLUP(fvl.Name)
ORDER BY GROUPING(fvl.Name), [Quantity] DESC;';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 2 - FİLTRE BAZLI SİPARİŞ GRAFİĞİ: tarih aralığında gün ve filtre değeri bazında adet ve net tutar (KDV dahil).
       NOT: @CompanyID NULL gelirse hiçbir satır dönmez. */
    IF @TranType = 2
    BEGIN
        IF @hasProductFilter = 0 OR @hasFilterValue = 0 OR @hasFilterValueLang = 0
        BEGIN
            SELECT CAST(NULL AS varchar(10)) AS [Date], CAST(NULL AS nvarchar(200)) AS [Series],
                   CAST(NULL AS int) AS [Quantity], CAST(NULL AS decimal(18,2)) AS [Amount] WHERE 1 = 0;
            RETURN;
        END

        SET @SQL = N'
SELECT
    CONVERT(varchar(10), CONVERT(date, ' + @DateCol + N'), 120) AS [Date],
    fvl.Name                          AS [Series],
    CAST(SUM(od.Quantity) AS INT)     AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK)   ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.ProductFilter pf       WITH (NOLOCK)   ON od.ProductID = pf.ProductID
INNER JOIN ' + @qDB + N'.dbo.FilterValue fv         WITH (NOLOCK)   ON pf.FilterValueID = fv.FilterValueID
INNER JOIN ' + @qDB + N'.dbo.FilterValueLanguage fvl WITH (NOLOCK)
       ON fv.FilterValueID = fvl.FilterValueID
      AND fvl.LanguageCode = @pLanguageCode
WHERE o.CompanyID    = @pCompanyID
  AND fv.FilterKeyID = @pFilterKeyID
  AND fv.Active      = ''1''
  AND fv.Deleted     = ''0''' + @DateFilter + @OrderFilter + N'
GROUP BY CONVERT(date, ' + @DateCol + N'), fvl.Name
ORDER BY [Date], [Series];';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 3 - GENEL SİPARİŞ TRENDİ: tarih aralığında gün bazında toplam adet ve net tutar. */
    IF @TranType = 3
    BEGIN
        SET @SQL = N'
SELECT
    CONVERT(varchar(10), CONVERT(date, ' + @DateCol + N'), 120) AS [Date],
    CAST(SUM(od.Quantity) AS INT)               AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od WITH (NOLOCK)
       ON o.ID = od.OrderID
WHERE o.CompanyID = @pCompanyID' + @DateFilter + @OrderFilter + N'
GROUP BY CONVERT(date, ' + @DateCol + N')
ORDER BY [Date];';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 4 - TÜM FİLTRELER PIE CHART: her filtre anahtarı ve değeri için adet ve net tutar. */
    IF @TranType = 4
    BEGIN
        IF @hasProductFilter = 0 OR @hasFilterValue = 0 OR @hasFilterValueLang = 0
           OR @hasFilterKey = 0 OR @hasFilterKeyLang = 0
        BEGIN
            SELECT CAST(NULL AS nvarchar(200)) AS [FilterKeyName], CAST(NULL AS nvarchar(200)) AS [FilterValue],
                   CAST(NULL AS int) AS [Quantity], CAST(NULL AS decimal(18,2)) AS [Amount] WHERE 1 = 0;
            RETURN;
        END

        SET @SQL = N'
SELECT
    fkl.Name                          AS [FilterKeyName],
    fvl.Name                          AS [FilterValue],
    CAST(SUM(od.Quantity) AS INT)     AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK) ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.ProductFilter pf       WITH (NOLOCK) ON od.ProductID    = pf.ProductID
INNER JOIN ' + @qDB + N'.dbo.FilterValue fv         WITH (NOLOCK) ON pf.FilterValueID = fv.FilterValueID
INNER JOIN ' + @qDB + N'.dbo.FilterValueLanguage fvl WITH (NOLOCK)
       ON fv.FilterValueID = fvl.FilterValueID
      AND fvl.LanguageCode = @pLanguageCode
INNER JOIN ' + @qDB + N'.dbo.FilterKey fk           WITH (NOLOCK) ON fv.FilterKeyID = fk.FilterKeyID
INNER JOIN ' + @qDB + N'.dbo.FilterKeyLanguage fkl  WITH (NOLOCK)
       ON fk.FilterKeyID = fkl.FilterKeyID
      AND fkl.LanguageCode = @pLanguageCode
WHERE o.CompanyID = @pCompanyID
  AND fk.Active    = ''1''
  AND fk.Deleted   = ''0''
  AND fv.Active    = ''1''
  AND fv.Deleted   = ''0''' + @DateFilter + @OrderFilter + N'
GROUP BY fkl.Name, fvl.Name
ORDER BY fkl.Name, [Quantity] DESC;';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 5 - MARKA BAZLI RAPOR: marka bazında adet ve net tutar (markasız ürünler 'Tanımsız'). */
    IF @TranType = 5
    BEGIN
        IF @hasBrand = 0
        BEGIN
            SELECT CAST(NULL AS nvarchar(200)) AS [BrandName],
                   CAST(NULL AS int) AS [Quantity], CAST(NULL AS decimal(18,2)) AS [Amount] WHERE 1 = 0;
            RETURN;
        END

        SET @SQL = N'
SELECT
    ISNULL(b.Name, N''Tanımsız'')      AS [BrandName],
    CAST(SUM(od.Quantity) AS INT)      AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK) ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.Product p              WITH (NOLOCK) ON od.ProductID = p.ProductID
LEFT  JOIN ' + @qDB + N'.dbo.Brand   b              WITH (NOLOCK) ON p.BrandID    = b.BrandID
WHERE o.CompanyID = @pCompanyID' + @DateFilter + @OrderFilter + N'
GROUP BY b.Name
ORDER BY [Quantity] DESC;';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 6 - KATEGORİ BAZLI RAPOR: ürünler kök kategorilerine (ParentID = 0) toplanarak adet ve net tutar döner.
       NOT: Bir ürün birden fazla kategoride ise siparişi birden fazla kök kategoride sayılır. */
    IF @TranType = 6
    BEGIN
        IF @hasProductCategory = 0 OR @hasCategory = 0 OR @hasCategoryLanguage = 0
        BEGIN
            SELECT CAST(NULL AS nvarchar(200)) AS [CategoryName],
                   CAST(NULL AS int) AS [Quantity], CAST(NULL AS decimal(18,2)) AS [Amount] WHERE 1 = 0;
            RETURN;
        END

        SET @SQL = N'
SELECT
    ISNULL(rcl.Name, N''Tanımsız'')    AS [CategoryName],
    CAST(SUM(od.Quantity) AS INT)      AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK) ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.ProductCategory pc     WITH (NOLOCK) ON od.ProductID = pc.ProductID
INNER JOIN ' + @qDB + N'.dbo.Category c             WITH (NOLOCK) ON pc.CategoryID = c.CategoryID
INNER JOIN ' + @qDB + N'.dbo.Category rc            WITH (NOLOCK)
       ON rc.' + @ParentCol + N' = 0
      AND c.CategoryPath LIKE N''%,'' + CAST(rc.CategoryID AS varchar(10)) + N'',%''
LEFT  JOIN ' + @qDB + N'.dbo.CategoryLanguage rcl   WITH (NOLOCK)
       ON rc.CategoryID  = rcl.CategoryID
      AND rcl.LanguageCode = @pLanguageCode
WHERE o.CompanyID = @pCompanyID
  AND ISNULL(c.Active,  ''1'') = ''1''
  AND ISNULL(c.Deleted, ''0'') = ''0''
  AND ISNULL(rc.Active, ''1'') = ''1''
  AND ISNULL(rc.Deleted,''0'') = ''0''' + @DateFilter + @OrderFilter + N'
GROUP BY rcl.Name
ORDER BY [Quantity] DESC;';

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END

    /* TRANTYPE 7 - EN ÇOK SİPARİŞ EDİLEN ÜRÜNLER: ilk @Top ürün (varsayılan 20), adet ve net tutar.
       NOT: @Top negatif gelirse TOP hata verir. */
    IF @TranType = 7
    BEGIN
        IF @hasProductLanguage = 0
        BEGIN
            SET @SQL = N'
SELECT TOP (@pTop)
    p.ProductCode                      AS [ProductCode],
    ISNULL(p.ProductCode, N'''')       AS [ProductName],
    CAST(SUM(od.Quantity) AS INT)      AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK) ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.Product p              WITH (NOLOCK) ON od.ProductID = p.ProductID
WHERE o.CompanyID = @pCompanyID' + @DateFilter + @OrderFilter + N'
GROUP BY p.ProductCode
ORDER BY [Quantity] DESC;';
        END
        ELSE
        BEGIN
            SET @SQL = N'
SELECT TOP (@pTop)
    p.ProductCode                          AS [ProductCode],
    ISNULL(pl.ProductName, p.ProductCode)  AS [ProductName],
    CAST(SUM(od.Quantity) AS INT)          AS [Quantity],
    CAST(SUM(' + @NetAmount + N') AS decimal(18,2)) AS [Amount]
FROM ' + @qDB + N'.dbo.[Order] o WITH (NOLOCK)
INNER JOIN ' + @qDB + N'.dbo.OrderDetail od         WITH (NOLOCK) ON o.ID = od.OrderID
INNER JOIN ' + @qDB + N'.dbo.Product p              WITH (NOLOCK) ON od.ProductID = p.ProductID
LEFT  JOIN ' + @qDB + N'.dbo.ProductLanguage pl     WITH (NOLOCK)
       ON p.ProductID = pl.ProductID
      AND pl.LanguageCode = @pLanguageCode
WHERE o.CompanyID = @pCompanyID' + @DateFilter + @OrderFilter + N'
GROUP BY p.ProductCode, pl.ProductName
ORDER BY [Quantity] DESC;';
        END

        EXEC sp_executesql @SQL, @ParamDef,
            @pCompanyID = @CompanyID, @pFilterKeyID = @FilterKeyID,
            @pStartDate = @StartD, @pEndDate = @EndD,
            @pLanguageCode = @LanguageCode, @pTop = @Top;
        RETURN;
    END
END
GO