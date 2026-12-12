SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

/*
	GÜVENLİK DÜZENLEMESİ - _AdminProcCompanyBransDiscountYedek

	Giderilen açıklar:
	1) @DBName doğrudan 'USE ' + @DBName ile birleştiriliyordu -> SQL Injection.
	   Çözüm: DB_ID() ile varlık kontrolü + QUOTENAME() + [db].sys.sp_executesql ile hedef DB'de çalıştırma.
	2) @SearchTerm LIKE içine string olarak gömülüyordu (TranType 11 ve 20) -> SQL Injection.
	   Çözüm: sp_executesql parametresi.
	3) @CompanyID NVARCHAR(MAX) -> NVARCHAR(10) ile gömülüyordu (ör: '1 or 1=1' 10 karaktere sığar) -> SQL Injection.
	   Çözüm: TRY_CAST ile INT doğrulama + parametre.
	4) @LanguageCode tırnak içine gömülüyordu -> SQL Injection.
	   Çözüm: sp_executesql parametresi.
	5) @RowStartIndex / @RowEndIndex INT olduğu için injection riski yoktu, tutarlılık için parametreye çevrildi.

	Dönen sütunlar, sıraları, isimleri ve result set sayısı DEĞİŞTİRİLMEDİ.
*/
create proc [dbo].[_AdminProcCompanyBransDiscountYedek]
@DBName				NVARCHAR(100),
@Trantype			int,
@RowStartIndex		int=0,
@RowEndIndex		int=10000,
@CompanyID			NVARCHAR(max)=null,
@LanguageCode			nvarchar(50)='TR',
@SearchTerm					nvarchar(500)=''
as

/* ÖNERİ: SET NOCOUNT ON eklenmesi önerilir; işlevi bozmaması için eklenmedi, sadece not düşüldü. */

DECLARE @sql nvarchar(max)
DECLARE @ExecProc nvarchar(300)
DECLARE @CompanyIDInt int

/*
	Eski kodda @DBName NULL ise EXEC (@DataBase+@sql) içinde NULL parça boş sayılır ve sorgu
	prosedürün bulunduğu (mevcut) veritabanında çalışırdı (test ile doğrulandı).
	Aynı davranış korunuyor: @DBName NULL ise mevcut DB'nin sp_executesql'i kullanılır.
*/
IF @DBName IS NULL
	SET @ExecProc = N'sys.sp_executesql';
ELSE IF @Trantype IN (11, 20)
BEGIN
	/* Var olmayan / hatalı DB adı ile işlem yapılmasını engeller (eski kodda USE hata veriyordu). */
	IF DB_ID(@DBName) IS NULL
	BEGIN
		RAISERROR(N'Geçersiz veritabanı adı.', 16, 1);
		RETURN;
	END

	/*
		Sorgu, QUOTENAME ile korunan DB'nin kendi sp_executesql'i ile çalıştırılır.
		Bu, 'USE db;' ile aynı etkiyi verir ama injection'a kapalıdır.
		ÖNERİ: Çağıranın erişebileceği DB'ler bir whitelist tablosu ile sınırlandırılmalı
		(şu an çağıranın yetkisi olan her DB'ye sorgu atılabilir).
	*/
	SET @ExecProc = QUOTENAME(@DBName) + N'.sys.sp_executesql';
END


/*
	TRANTYPE 11: Firma listesi.
	Silinmemiş (deleted <> 1) ve adı boş olmayan firmaları CompanyID ve "CompanyName CompanyCode" şeklinde döner.
	@SearchTerm verilirse ad+kod üzerinde arama yapar. Genelde firma seçim dropdown / arama kutusu için kullanılır.
	Dönen sütunlar: CompanyID, CompanyName
*/
if @Trantype=11
begin
SET @sql =
	N'
	select CompanyID, CompanyName + '' '' + isnull(CompanyCode,'''') as CompanyName
	from Company
	where deleted <> 1 and CompanyName<>''''
	'
	if(nullif(@SearchTerm,'') is not null)
	begin
		/* Eskiden: like ''%' + @SearchTerm + '%'' (injection). Artık parametre. */
		set @sql+=N' and  CompanyName + '' '' + isnull(CompanyCode,'''') like N''%'' + @SearchTerm + N''%'' ';
	end
	set @sql+=N' order by CompanyName';

	exec @ExecProc @sql,
		N'@SearchTerm nvarchar(500)',
		@SearchTerm = @SearchTerm;
end


/*
	TRANTYPE 20: Seçili firmanın marka iskonto listesi (sayfalı).
	Tüm aktif markaları (@LanguageCode diline göre adıyla) listeler, CompanyBrand ile LEFT JOIN yapar:
	firmaya tanımlı markalarda PlatformID / BrandDiscount1 dolu ve SelectedFlag = 1, tanımsızlarda SelectedFlag = 0 olur.
	@SearchTerm ile marka adında arama, @RowStartIndex - @RowEndIndex ile sayfalama yapılır.
	Result set 1: Row, BrandID, Name, PlatformID, BrandDiscount1, SelectedFlag
	Result set 2: Toplam kayıt sayısı (isimsiz tek sütun)
*/
if(@Trantype=20)
begin

	/*
		Eski kodda bu parametrelerden biri NULL ise dinamik SQL tamamen NULL olur ve hiçbir şey dönmezdi.
		Aynı davranış korunuyor.
	*/
	IF @CompanyID IS NULL OR @LanguageCode IS NULL OR @RowStartIndex IS NULL OR @RowEndIndex IS NULL
		RETURN;

	/*
		@CompanyID sadece sayısal değer kabul eder (injection engeli).
		Boş string TRY_CAST ile 0 olacağı için ayrıca reddedilir (eski kodda sözdizimi hatası veriyordu).
		NOT: CompanyBrand.CompanyID BIGINT ise buradaki INT tipleri BIGINT yapılmalı.
	*/
	SET @CompanyIDInt = TRY_CAST(@CompanyID AS int);
	IF @CompanyIDInt IS NULL OR LTRIM(RTRIM(@CompanyID)) = N''
	BEGIN
		RAISERROR(N'Geçersiz CompanyID.', 16, 1);
		RETURN;
	END

Set @sql =N'DECLARE @CountBrandIDs int
/* GEREKSİZ: Dinamik SQL kendi kapsamında çalıştığı için #TempBrand burada hiçbir zaman önceden var olmaz; kontrol işlevsiz. */
IF OBJECT_ID(''tempdb..#TempBrand'') IS NOT NULL
  DROP TABLE #TempBrand;
WITH
 BrandRows
AS (SELECT
  ROW_NUMBER() OVER (ORDER BY Brand.BrandID ASC) AS Row,
  *
FROM (SELECT DISTINCT
  Brand.BrandID,
  BrandLanguage.BrandName as Name,
   cb.PlatformID,
    cb.BrandDiscount1,
  Cast(Case when cb.PlatformID is null then 0 else 1 end as bit) SelectedFlag
FROM Brand'
set @sql+=N'
 left join
CompanyBrand cb on cb.BrandID= Brand.BrandID
and cb.CompanyID = @CompanyID
INNER JOIN BrandLanguage
  ON BrandLanguage.BrandID = Brand.BrandID
/* GEREKSİZ: "1 = 1" ve "(0 = 0)" filtreye bir etkisi olmayan kalıntılar. */
WHERE 1 = 1
AND Brand.deleted = 0
AND BrandLanguage.LanguageCode = @LanguageCode
AND (0 = 0)'

 IF not ISNULL(@SearchTerm,'')=''
	 BEGIN
		/* Eskiden: LIKE ''%'+@SearchTerm+'%'' (injection). Artık parametre. */
		set @sql+=N' and BrandLanguage.BrandName  LIKE N''%'' + @SearchTerm + N''%''  '
	 END

set @sql+=
N'
) AS Brand)
'

/*
	GEREKSİZ: Temp tabloya yazıp ayrıca COUNT almak yerine COUNT(*) OVER() ile tek sorguda yapılabilir.
	Ancak bu ikinci result set yapısını değiştireceği için dokunulmadı.
*/
set @sql+=N'
SELECT
  * INTO #TempBrand
FROM BrandRows
SET @CountBrandIDs = (SELECT
  COUNT(BrandID)
FROM #TempBrand)
SELECT
  *
FROM #TempBrand
WHERE Row BETWEEN @RowStartIndex AND @RowEndIndex


  SELECT
  @CountBrandIDs

 '

	exec @ExecProc @sql,
		N'@CompanyID int, @LanguageCode nvarchar(50), @SearchTerm nvarchar(500), @RowStartIndex int, @RowEndIndex int',
		@CompanyID     = @CompanyIDInt,
		@LanguageCode  = @LanguageCode,
		@SearchTerm    = @SearchTerm,
		@RowStartIndex = @RowStartIndex,
		@RowEndIndex   = @RowEndIndex;
end
GO
